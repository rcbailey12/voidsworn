extends Node3D
# The battle scene: the game's board, ships, camera, HUD and sound around the rules API (godot/rules/API.md).
# The scene never writes rules state. It sends commands (move, fire, ability, order, end activation), plays back the
# event stream with animation at the game's pace (B2: tables PACE, Enter or Space hurries the enemy), and draws from
# view() snapshots: each batch of events carries the view taken right after it, and the picture is synced to that view
# once the batch has played (hull and shield bars change as the shots land, not before).
#
# Command line (after --): --scenario s1 | --seed N | --fac hegemony|corsair | --map belt | --bot (both sides on AI)
#   --shots <folder> (screenshot job: saves PNGs at fixed moments and quits) | --quit-after N (seconds)
#
# Controls as today's game (index_test.html): click your ship, click a gold hex to move, click an enemy to fire every gun
# that bears (1-6 pick one), Q/E turn in place, Backspace steps back through the plan, then undoes a move (issues 1589, 1450), B brace, X ram, Tab next ship, Enter end activation (or hurry the
# enemy), Space hurry, Esc cancel, R threat map, V arcs, T top-down, F focus, Home reset view; right-drag orbit,
# left-drag or WASD pan, wheel zoom.

signal finished(result: Dictionary)
signal storm_drained(pos: Vector3, unit_id: String, footprint: PackedVector3Array)
signal arrival(units: Array)   # F1: reinforcements are arriving (the acceptance trace films it)
signal wings_together(n: int)   # F1: your strike craft just started their moves together (the trace films it)
signal recording_cue(kind: String, text: String)
signal cover_dropped(surface_mesh_pipes: int, drop_us: int)

# Set only by the load bench for its first uncovered draws. Time synchronous
# main-thread work, never the frames spent awaiting a worker or animation.
var live_cpu_trace := Callable()


func _live_cpu_start() -> int:
	return Time.get_ticks_usec() if live_cpu_trace.is_valid() else -1


func _live_cpu_end(start_us: int, action: String, actor = "") -> void:
	if start_us >= 0 and live_cpu_trace.is_valid():
		live_cpu_trace.call(action if actor == "" else "%s[%s]" % [action, actor], start_us, Time.get_ticks_usec())

const API := preload("res://rules/battle_api.gd")
const JSM := preload("res://rules/jsm.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: old faction ids still accepted on the command line
const Words := preload("res://rules/words.gd")   # issue 4093: hull_text and ship_with_article, without the whole campaign
const Board := preload("res://render/board.gd")
const BL := preload("res://world/board_look.gd")
const ShipView := preload("res://render/ship_view.gd")
const CamRig := preload("res://render/camera_rig.gd")
const CamDirector := preload("res://render/camera_director.gd")
const StageIn := preload("res://render/stage_in.gd")   # issue 1434 (LOAD22): new meshes' first draws spread over the load
const MESH_RETIRE := preload("res://render/mesh_retire.gd")
const Parked := preload("res://render/parked.gd")   # issue 4274: left for good, not just paused by an F9 note
const LoadClock := preload("res://main/load_clock.gd")   # issue 3010: click to first order, off unless VS_LOAD_CLOCK is set
const HT := preload("res://render/hull_table.gd")
const FLOOK := preload("res://fx/faction_look.gd")   # issue 1205: faction colours come from fx/faction_looks.json only
const WEAPON_FX := preload("res://fx/fx_weapons.gd")
const STATUS_FX := preload("res://fx/fx_status_tick.gd")
const SPECIAL_FX := preload("res://fx/fx_special.gd")
const HUD := preload("res://ui/battle/hud.gd")
const HudModel := preload("res://ui/battle/hud_model.gd")   # issue 4093: the pure read model behind the HUD blocks
const ThreatWatch := preload("res://ui/battle/threat_watch.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")   # issue 1454 KEY-1: InputMap keybindings
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const Fx := preload("res://scenes/battle/fx_stub.gd")
const Sfx := preload("res://audio/sfx.gd")
const WeaponWeight := preload("res://fx/weapon_weight.gd")
const DeathAudio := preload("res://audio/death_audio.gd")
const Backdrop := preload("res://render/backdrop.gd")
const PG := preload("res://render/placeholder_guard.gd")
const LOOK := preload("res://render/look.gd")
const WORLD_SKY := preload("res://world/world_sky.gd")
const SKY_READ := preload("res://render/sky_read.gd")
const BattleLens := preload("res://fx/battle_lens.gd")
const LIVING := preload("res://world/world_living.gd")

const Teaching := preload("res://ui/campaign/campaign_tips.gd")
const PlayLog := preload("res://scenes/battle/play_log.gd")
const FLIGHT := preload("res://scenes/battle/battle_flight.gd")   # issue 4242: flight and glide planning, rest poses
const ARCS := preload("res://scenes/battle/battle_arc_fans.gd")   # issue 4242: firing-arc fans and reach-cell outlines
const VOLLEY := preload("res://scenes/battle/battle_volley_math.gd")   # issue 4242: volley arrivals, breaks and echoes
# F1: move hexes are blue (board.gd REACH_*: a colour no terrain uses); targets red; a target that would bear from the
# planned hex orange; the targeted enemy white-hot
const REACH_C := Board.REACH_FILL
const EMBER_3D := ShipView.EMBER   # the ring under the ship that is up (issue 271: ember, lime retired R191)
const REACH_RING := Board.REACH_RING
const REACH_HOT := Board.REACH_HOT
# issue 1374 (R362): every ring and line colour comes from the one line style's role table (render/line_style.gd)
const TARGET_RING: Color = Board.LS.ROLE["target"]
const TARGET_PLAN: Color = Board.LS.ROLE["target_plan"]
const TARGET_ON: Color = Board.LS.ROLE["target_on"]
const QUAD_NAME := ["prow", "starboard", "rear", "port"]
const SEC_NAME := {"prow": "fore", "mid": "core", "eng": "engines"}
const CommsKind := preload("res://ui/battle/comms_banner.gd").Kind
const CommsFaces := preload("res://ui/captain_face.gd")
const CommsPortraits := preload("res://portraits/portraits.gd")
const MOVE_PER := {"sunward": 1.25, "meridian": 0.75, "hullbreakers": 0.85, "chorus": 1.1, "glasswrights": 1.0, "eclipse": 0.6}
# F2 move pace (R64, Nov 1: about twice as slow, one ship at a time): ms per hex for an escort and for a battleship or
# bigger (in between by size; the faction factor above enters as its square root), the build-and-bleed allowance, the cap
# on one move, the weight of a 60 degree turn in hexes (escort, battleship), strike craft against a hull their size
# Issue 4256 (Playtest 7 notes 019 "squadrons fly way too fast" and 026 "movement just feels really fast in general
# still for small ships"): an escort's hex time 560 to 680 ms (an Eclipse frigate about 534 to 648 ms a hex), easing
# to nothing at battleship size, and strike craft 0.35 to 0.6 of it (a wing about 187 to 389 ms a hex, still the
# quickest thing on the board, RULEBOOK 7.8). An escort's turn weight 0.6 to 0.5 keeps its turns as quick as before
# (680 x 0.5 is about 560 x 0.6, "quick turns, short burns"), so only its travel is heavier. Tuning values chosen by
# eye (7.7); rules results unchanged (7.4).
const MOVE_HEX := [680.0, 860.0]
const MOVE_LEAD := [250.0, 450.0]
const MOVE_CAP := 7000.0
const MOVE_ROT := [0.5, 1.1]
const MOVE_SQUAD := 0.6
const MOVE_SK_MAX := 1.4     # the size scale runs past battleship at half slope (dreadnought 1.25, bosses up to 1.4), by eye
const MOVE_CRUISE := 0.8      # a hull cruises a hex in this share of its hex time; building and bleeding speed fill the rest
# Issue 1581 (Nov 21 outside motion audit: frigates "snappy and weightless beside capitals"): an escort flies a little
# firmer. Its hex time grows by up to 14 percent (a frigate's peak burn about 36 to 31 units a second) and its turn
# weight by up to 30 percent (about 123 to 95 degrees a second), easing to nothing at battleship size, so nothing from a
# battleship up changes. Cinematic flown moves only.
const ALT_BAND := preload("res://render/altitude_band.gd")   # issue 1582
const REST_POSE := preload("res://render/rest_pose.gd")   # issue 2471: the drawn rest pose (RULEBOOK 7.10a)
const BLOCKERS := preload("res://world/blocker_visuals.gd")   # issue 2471: its solid-hex inventory
const MOVE_ESCORT_PACE := 1.14
const MOVE_ESCORT_TURN := 1.3
const NO_READY_GUN_IN_RANGE := "No ready gun can reach it."
# Issue 4042 (First-10-Minutes audit, issue 3878): every card is at most two plain sentences about the input it teaches.
# "select" swaps its Brace clause for the player's faction (_tip_body): a fleet that cannot Brace never reads about it,
# and no other faction reads a Glasswright exception. "move" does the same for the two fleets with no shields (issue 4554).
const TIPS := [
	["select", "Moving and facing", "Click a blue hex to plan your move, Q or E to turn, and Enter or Space to confirm. Moving 3 or more hexes makes you harder to hit, and Brace trades firing for less hull damage."],
	["target", "Firing", "Click an enemy on a red hex to aim, then click it again or press Enter or Space to fire. Keys 1 to 6 arm one gun, and Esc clears the plan."],
	["fired", "Taking turns", "Sides alternate one ship at a time until every ship has acted. Press Space or G to end this ship early, or Tab for the next ship."],
	["move", "Shields and hull", "The blue bar shows shields shared by all sides of your ship. The pale bar shows hull."],
	["threat", "Threat map", "Press R to see enemy fire next turn. Darker hexes take more fire."],
	["reinforce_warn", "More ships are coming", "A glowing strip on the map edge marks where reinforcements will enter. New arrivals act in the turn order like any other ship."],
	["close", "Ram", "Press X to ram an enemy dead ahead. Check the recoil before committing."],
	["objective", "Objectives", "This fight's goal sits at the top left, under YOUR TURN. Completing it wins the battle even with enemy ships still on the board."],
	["resolve", "Admiral's Command", "Hover over Command to see its effect and what waiting adds. Press twice to give the order."],
]
# Issue 4554: a sector flagship fight is won by none of the ways the player has learned, so its card comes before the others.
# It has its own id, so an Objectives card taught by a Relay earlier in the run never uses it up.
const TIP_FLAGSHIP := ["flagship", "Flagship fight", "Only destroying the enemy flagship wins this fight, even if its escorts break and run. You cannot retreat."]
const TIP_NO_SHIELDS := {   # faction -> [title, body]: every hull of theirs has a shield pool of 0
	"chorus": ["Regrowth", "Your ships have no shields, only hull. Every damaged ship regrows some of it at the start of each round."],
	"eclipse": ["Rising hulls", "Your ships have no shields, only hull. A ship marked RISES reassembles the round after it is destroyed."],
}
const TIP_SELECT_NO_BRACE := "Click a blue hex to plan your move, Q or E to turn, and Enter or Space to confirm. Moving 2 or more hexes makes you much harder to hit."
# Issue 5392 (Wave A, Tech #1/#8/#9): self-evident action tips wait for player hesitation while pulsing legal cues first.
# Hazard and rule tips (flagship, Ram, reinforcements, objective, Command, shields/hull, threat) remain immediate.
const TIP_HESITATION_IDS := ["select", "target", "fired"]
const TIP_HESITATION_PULSE_S := 3.0
const TIP_HESITATION_DELAY_S := 16.0   # 15.0 to 20.0 s hesitation fallback window
const TIP_PULSE_HZ := 0.5              # slow 2.0 s breath period (under WCAG 2.3.1 3 Hz limit)
const TIP_PULSE_CALM := 0.45           # steady cue under Reduce Motion or Reduce Flashing

var args := {}
var api
var TBL := {}               # the rules tables (FACTIONS, ADMIRALS, ABILITIES, ORDERS, ARC_NAME, PACE ...), read only
var PACE := {}
var V := {}                # the view the picture is synced to
var VU := {}               # id -> unit in V
var _blast_shooter := {}   # novaDamage inputs copied while indexing this view, never a live rules reference
var _blast_rim: MeshInstance3D
var _rim_hexes := []
var _blast_lock_sig := ""   # issue 5244: shooter|q,r|due_round of the Daybreak lock already seen
var _batch_skipped := false; var _announce_sync_lock := false
var _nova_empty := false
var disp := {}             # id -> {hp, sh} as drawn (changes as hits land)
var regen_unlocks := {}    # id -> number of lock expiries played, so a late hit cannot restore an expired lock
var views := {}            # id -> ShipView
var _wing_due := {}        # wing id -> its launch_run while its first craft is still flying in (_step_wing_arrivals)
var wrecked := {}
var wreck_bows := {}
# Only the deaths of the action that set a mark take its look: any next action clears the marks (Artoo on PR 1666: a ram
# both ships survived must not turn a later torpedo kill into a ram death). The marks are read once from the whole batch
# when it starts (view_causes), so no playback branch (the grouped volley path skips _play_event) can miss an action.
var _view_cause := {}      # dying unit id -> "ram", for the batch being played
var _flag_hull_warned := false
const VIEW_CAUSE_ACTIONS := ["fire", "move", "ram", "ability", "blink", "activation", "command", "order", "tick", "round", "wing", "pulled", "burning"]
var board: Node3D
var cam: Camera3D
var hud: CanvasLayer
var fx: Node3D
var sfx: Node
var death_audio: Node
var adaptation_heard := false
var env: Environment
var _world_environment: WorldEnvironment
var batches: Array = []
var busy := false
var think_task := -1
var thinking := false
var speed := 1.0           # the game's SPEED (duration multiplier)
var user_speed := 1.0      # Speed: normal (1) or fast (0.45)
var movement := "cinematic"  # Movement: cinematic (heavy ships, R50) or brisk (the earlier motion)
var move_frames := ""        # --move-frames <dir>: a frame per rendered frame while ships burn (before and after captures)
var burns_live := 0          # moves under way (F2 pace check: ships move one at a time)
var move_s_round := {}       # round -> game seconds of enemy moves (F2: moves play at their own pace, outside the round budget)
var game_t := 0.0             # game-clock seconds since the battle scene started (scaled by --fast like every animation)
var pace_kind := {}           # event kind -> game seconds spent playing it in enemy batches (where the wait goes)
var pace_enemy := {}          # round -> game seconds spent playing the enemy's activations (the player's wait, B2 target 12 s, limit 15 s)
var skip := false
var sel := ""              # selected ship id
var inspect := ""          # enemy shown in the panel
var armed := -1
var mode := ""
var reach_states: Array = []
var _reach_sel := ""; var _reach_ver := -1; var _tip_out: Variant = null
var reach_map := {}        # "q,r" -> state (best facing)
var reach_alt := {}        # "q,r" -> [states] (all facings, for Q/E on a hovered hex)
var hover := Vector2i(99999, 99999)
var hover_pick := {}       # "q,r" -> chosen facing index into reach_alt
var threat_on := false
var danger_on := true         # #271: the reach hatching on the board in your turn (how many enemies can reach each hex)
var arcs_on := true
# Issue 4407: the saved overlay switches and the Floating Combat Text choice (campaign_tips.gd OVERLAY_DEFAULTS), and
# Cinematic view, which hides the lot for a look at the battle and is never saved.
var _ov: Dictionary = Teaching.overlay_opts({})
var _cinematic_mode := false
var floats: Array = []
var ended := false
var fired_in_act := {}     # unit id -> weapons fired this activation (volley pace)
var aim := {}              # issue 1211: the enemy volley playing now, {"a": attacker id, "t": target id}; its target is ringed and named
var _fire_aim := {}        # R570 (issue 3350): player volley firing on an enemy, {"a": attacker, "t": target, "land": land}; hex highlight + corner brackets only, zero circles/rings
var _target_sil_uid := ""  # issue 4340: active targeted/hovered enemy carrying the occluded stencil silhouette proxy
const AIM_RING: Color = Board.LS.ROLE["aim"]   # issue 2464: the "aim" line style role (#ff4433)
const FLOAT_LANE_SHIELD := -26.0   # a ship's shield number sits one line above its hull number (issue 1211)   # the target ring under an enemy volley (glass_shell ALERT: danger)
var tips := {}
var tips_off := false
var tip_pending := ""
var tip_current := ""
var tip_dismissed := {}
var tip_slot := ""
var tip_shown_slots := {}
var tip_card_slot := ""      # the activation the card on screen came up in
var tip_card_old := false    # the turn has passed to another ship since, so the card gives way to the next one due (issue 4554)
var tip_handed := false
var tip_enemy_done := false
var tip_shot := false
var tip_hesitation_delay := TIP_HESITATION_DELAY_S
var tip_hesitation_pulse_at := TIP_HESITATION_PULSE_S
var tip_hesitation_active := false # opt-in for headless checks; auto-on when live battle _process runs
var tip_hesitation_t := 0.0
var _tip_hesitation_id := ""
var _tip_hesitation_slot := ""
var tip_pulse_id := ""
var tip_pulse_strength := 0.0
var _tip_pulse_quant := -1
var _tip_pulse_hexes: Array[String] = []
var _tip_pulse_rect := Rect2()
var _tip_pulse_panel: Panel
var _tip_pulse_box: StyleBoxFlat
var bot := false:
	set(v):
		bot = v
		_sync_handoff()
var bot_t := 0.0
var bot_moved := {}
var bot_ab := {}
var bot_cmd_used := false
var wing_sel := ""          # one of your squadrons picked for a standing order
var cmd_armed_t := -9.0
var cine := "key"          # cut-ins: "key" moments, "all" attacks, "off" (settings)
var brisk_camera := false
var kill_cam := false
var cam_director := CamDirector.new()
var cine_saved := {}
var _cut_overlay_alpha := 1.0
var _cut_plate_attacker := ""
var _cut_plate_target := ""
var follow := true          # follow enemy activations with the camera (settings)
var cam_saved := {}
const ROUTINE_CAMERA_NAMES := {"lance": "Lance cut-ins", "torp": "Torpedo cut-ins", "volley": "Volley cut-ins", "follow": "Enemy camera follow"}
var _skipped_camera_kinds := {}
var _routine_shot_cut := ""
var _routine_follow := false
var _acting := ""   # the enemy ship whose activation plays now
var _follow_ship := ""
var _chain_next_fire := false
var _fixed_objective := Vector3.INF
var _shot_cut_timer: SceneTreeTimer
var shots_dir := ""
var torp_snapped := 0      # issue 1531: torpedo salvos captured so far (--torp-max)
var torp_ft := {}          # issue 1379: frame times through one torpedo salvo (--torp-shots DIR --torp-ft)
var t_start := 0.0
var marker_root: Node3D
var backdrop: Node3D
var gfx = null            # G4 fx (res://fx/fx.gd) when present
var music: Node = null    # the music player when the game shell gave one
var world = null          # G4 world (res://world/world.gd) when present
var key_light: DirectionalLight3D
var _shadow_low := false
var fill_light: DirectionalLight3D
var arrow: MeshInstance3D
var path_dots: MultiMeshInstance3D
var path_line: MeshInstance3D
var errors: Array = []
var result := {}
var battle_cfg := {}
var ai_level := ""         # "veteran" or "standard" (settings); empty keeps the rules default
var in_campaign := false   # a campaign battle (no quit to title: the run decides what a battle ends as)
var can_retreat := false   # campaign battles (not against a sector flagship): the top bar offers Retreat
var round_save_cb: Callable = Callable()   # issue 1451: campaign battles save each round start once it has settled (main.play_api)
var round_status_cb: Callable = Callable() # durable_round(wait) for the asynchronous campaign writer
var pause_cb := Callable()   # issue 4302 (B1): main.gd's pause menu over this battle; a bare battle keeps its own list
var _round_pending := false
var round_saved := 0                       # the newest round handed to round_save_cb
var round_on_disk := 0                     # the newest confirmed write (0: only the pre-fight save)
# Issue 1434: the title's own backdrop (main.gd sets it with showcase). Tests and benches set showcase alone for a battle
# that takes no turns; only the title backdrop is capped at High, silent and skips the combat warm-up.
var title_backdrop := false
var showcase := false     # the title screen's decorative battle (campaign3d.js setupShowcase): no HUD, no turns, no input, slow orbit
var music_hits := 0        # issue 1448: hits landed this round by either side, fed to the music as `shots`
var boss_fight := false    # a sector flagship fight, finale, or boss-grade vault fight: boss music and the champion fanfare
var _vault_boss_fight := false   # boss-grade non-boss stop (e.g. chain_vault_3): boss rules/audio, retreat allowed
var finale_fight := false  # R78 Q18: the run's final battle lights the new sun over the board, sector by sector
var external := false      # run by godot/main (campaign or quick battle): no own restart, the end card says Continue
var last_progress := 0.0   # real time of the last event batch or intentional wait for player input
var _last_watch := 0.0
var softlock_s := 60.0
# ---- F1 activation layer (UI only; the rules are untouched): the ship that is up, a rehearsed move, a target
var plan = null               # a rehearsed move: the reach state the ghost shows; nothing goes to the rules until it is confirmed
var plan_k := ""              # its hex
var target := ""              # the aimed enemy. Fire, Enter or a second click with its card open commits the plan.
var _pinned_uid := ""         # H6-B (R570): the one ship whose floating target card is pinned beside it
var atk = null                # a rehearsed attack-move on that target: {st, n, of} (the target is out of reach from here)
# Issue 1589 (Ryan, Nov 22 2026): the whole turn is planned on the ghost, then one commit plays it as one event. aims are the
# planned volleys from the ghost ({tid, guns}); plan_steps holds what the plan looked like before each step, so Backspace
# takes one step back. Nothing here reaches the rules until the commit.
var aims: Array = []
# Issue 4128 (Track 1C): explicit input state machine over planning and targeting state so mode switches,
# cancels, undos, hover locks and End ship (Space) never observe stale combinations of the loose fields.
enum InputState { IDLE, MOVE_PLANNED, AIM_CONFIRMED, MODE_TARGETING }
var input_state: InputState = InputState.IDLE
# Issue 2033 (AAA item 7): each pick may call a priority section ({tid, guns, sec}; sec "" = none, else "prow", "mid", "eng").
# The target bar offers it once the enemy is aimed; the rules apply it at the commit (rules.gd calledAim, TB.CALLED_SHOT).
const CALLED_NAME := HudModel.CALLED_NAME   # issue 4054 B2: the plate cells' names, so a called shot reads (MID)
var plan_steps: Array = []
var up_idx := -1              # fleet-list index of the last ship handed over (the next hand-over goes on from there)
var handed_t := -9.0          # real time of the last hand-over: Space cannot end a ship in its first half second
var _handover_gen := 0
var ghost: Node3D             # the planned position: a see-through copy of the hull
var ghost_hull: Node3D
var _ghost_pose := Transform3D.IDENTITY
var ghost_for := ""
var _preview_model: ShipView
var _flight_previews := {}
var ending := false           # the game is ending a ship that has nothing left to do
var arrived := {}             # reinforcements: id -> round they arrived (NEW in the fleet list, a pulse on the board)
var plog = PlayLog.new()
var tail_round := -1          # the round whose enemy tail (every one of your ships done) got its "Enemy turn" banner
var chime_round := -1         # the round whose first hand-over played the "your turn" cue


# issue 1434 (LOAD29 warm title: a 1043 ms main-thread step in the backdrop's start, nothing named): when this node was
# made, so the ready line says how long instancing the scene and its children's _ready took
var made_us := Time.get_ticks_usec()


func _ready() -> void:
	var main_node := get_node_or_null("/root/Main")
	if main_node != null and "settings" in main_node and main_node.settings is Dictionary and not bool(main_node.get("bot_mode")):
		KeyBindings.apply(main_node.settings.get("key_bindings", {}))
	else:
		KeyBindings.ensure_defaults()
	# The title backdrop has its own args from Main. A finished quick battle can open the title in the same process.
	# Reading the process args again there would run its capture a second time on the title viewport.
	if not showcase:
		_args()
	if title_backdrop:
		stage.max_step = 1   # still spread first draws for any geometry the small warm proxy cannot represent
	if _sliced():
		stage.start(self)   # issue 1434 (LOAD22): from the first mesh on, so the effect pools and the board are spread too
	var t_ready := Time.get_ticks_usec()
	if title_backdrop and str(args.get("quality", "max")) == "max":
		args["quality"] = "high"   # issue 1434 (item 10): the title's backdrop is capped at High (its MSAA stays the menu's, LOAD34b)
	t_start = Time.get_ticks_msec() / 1000.0
	bot = bot or args.has("bot")
	shots_dir = str(args.get("shots", ""))
	if args.has("breach-shots"):
		shots_dir = str(args["breach-shots"])
	if args.has("move-frames"):
		shots_dir = str(args["move-frames"])
	if args.has("f1-trace"):
		shots_dir = str(args["f1-trace"])
	if args.has("ui-shots"):
		shots_dir = str(args["ui-shots"])
	if args.has("tree-shots"):
		shots_dir = str(args["tree-shots"])
	if args.has("torp-shots"):
		shots_dir = str(args["torp-shots"])   # issue 1379: eight frames of every torpedo and rocket volley, close (torp-cam, default 34)
	_load_opts()
	if shots_dir != "" or args.has("sheet-check"):
		tips_off = true   # screenshot jobs: no onboarding tip card covering the top of the screen
	if args.has("movement"):
		movement = str(args["movement"])
	if args.has("reduce-motion"):
		reduce_motion = true
	var rp := {"args": Time.get_ticks_usec() - t_ready}   # issue 1434 (LOAD22 warm: 1.8 to 2 s, not split): _ready's parts
	var t_p := Time.get_ticks_usec()
	_build_world()
	StageIn.hide_layer_from(cam, [key_light])
	stage.cam = cam
	rp["world"] = Time.get_ticks_usec() - t_p
	var bw_sum := 0
	for k in _bw_us:
		rp["world:" + str(k)] = _bw_us[k]
		bw_sum += int(_bw_us[k])
	rp["world:other"] = int(rp["world"]) - bw_sum
	t_p = Time.get_ticks_usec()
	sfx = Sfx.new()
	sfx.name = "Sfx"
	sfx.silent = title_backdrop   # issue 1434 (W4): the backdrop loads no sound bank and never writes the shared sfx bus
	sfx.battle_accent.connect(_music_accent)
	add_child(sfx)
	sfx.cam = cam
	sfx.focus_fn = func() -> Variant: return _pos(sel) if sel != "" and views.has(sel) else null   # issue 2034: a voice near the selected ship is the last one stolen
	death_audio = DeathAudio.new()
	death_audio.sfx = sfx
	add_child(death_audio)
	rp["sound"] = Time.get_ticks_usec() - t_p
	t_p = Time.get_ticks_usec()
	hud = HUD.new()
	add_child(hud)
	board.grid_layer_changed.connect(_set_overlay.bind("ov_grid"))   # Z brought a hidden grid back
	_apply_overlays()
	rp["hud"] = Time.get_ticks_usec() - t_p
	hud.action.connect(_on_hud_action)
	hud.weapon_hover.connect(_on_weapon_hover)   # issue 3999: a look, never an action (no click sound, nothing changes)
	hud.ui_hover_entered.connect(_clear_board_hover)   # issue 4128: entering HUD panels clears stale board move hover
	hud.rescaled.connect(_refresh_ui)   # UI pass: the HUD was rebuilt for a new window size
	hud.rescaled.connect(_frame_planning)
	if showcase:
		hud.visible = false
		cam.input_enabled = false
		set_process_unhandled_input(false)
		tips_off = true
	if DisplayServer.get_name() != "headless":
		print("[load] battle scene ready in %d ms%s (%s; made %d ms before its ready: the scene's instancing and its children's ready)" % [(Time.get_ticks_usec() - t_ready) / 1000, " (title backdrop)" if title_backdrop else "", _us_ms(rp), (t_ready - made_us) / 1000])
	if stage_mode:
		_stage_snapshot()   # issue 3055: the clean stage, put back by reset_encounter before each later battle
	if not external:
		start_default()
	# issue 4093: the screenshot jobs live in battle_capture.gd, loaded on first use (_capture)
	if args.has("breach-shots"):
		_capture().breach_shots(self)
	elif args.has("move-frames"):
		_capture().move_frames(self)
	elif args.has("sheet-check"):
		_capture().sheet_check(self)
	elif args.has("planet-shot"):
		_capture().planet_shot(self)
	elif args.has("tree-shots"):
		_capture().tree_shots(self, str(args.get("tree-shot", "role")))
	elif args.has("ui-shots"):
		# UI pass layout check (ui/battle/ui_shots.gd): five moments, a still and an overlap check each
		var us: Node = load("res://ui/battle/ui_shots.gd").new()
		us.name = "UiShots"
		add_child(us)
		us.run(self)
	elif args.has("f1-trace"):
		# F1 acceptance trace (scenes/battle/f1_trace.gd): the phased-activation checklist through the real input handlers
		var tr: Node = load("res://scenes/battle/f1_trace.gd").new()
		tr.name = "F1Trace"
		add_child(tr)
		tr.run(self)
	elif shots_dir != "":
		_capture().shots(self)


func _args() -> void:
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		var k := a[i]
		if k.begins_with("--"):
			k = k.substr(2)
			if i + 1 < a.size() and not a[i + 1].begins_with("--"):
				args[k] = a[i + 1]
				i += 1
			else:
				args[k] = true
		i += 1


# ---------------------------------------------------------------- setup

# Issue 4205 (LD-15): the smoke cards take the board's sun, the landmark key's bearing and colour (world.gd keeps what
# LOOK.landmark_rig returned), with an ambient fill dimmed and tinted by a dead star or the board's planet light.
const SMOKE_AMB := Color(0.14, 0.12, 0.20)


func _smoke_sun() -> void:
	if gfx == null or not is_instance_valid(gfx) or not gfx.has_method("set_sun_light"):
		return
	var lm = world.get("_landmark") if world != null and is_instance_valid(world) else null
	if not (lm is Dictionary) or (lm as Dictionary).is_empty():
		gfx.set_sun_light(LOOK.sky_sun_direction(), LOOK.KEY_COL, SMOKE_AMB)
		return
	var d: Dictionary = lm
	var col: Color = d.get("sun_col", LOOK.KEY_COL)
	var amb := SMOKE_AMB
	if str(d.get("kind", "open")) == "deadstar":
		amb = SMOKE_AMB.lerp(col * 0.16, 0.5)
	elif d.get("fill_col") is Color:
		amb = SMOKE_AMB.lerp((d["fill_col"] as Color) * 0.18, 0.35)
	var dir: Vector3 = d.get("key_dir", LOOK.sky_sun_direction())
	gfx.set_sun_light(dir, col, amb)


# issue 1518 (LOAD25 cold: a close during the battle's first frame waited on its 0.7 s world setup, most of it the 8K
# sky): the game starts reading the sky on a worker when it starts (main.gd), and the battle only collects it
static func prefetch_sky() -> void:
	SKY_READ.prefetch(str(ShipView.manifest().get("sky", "")), Engine.get_main_loop() as SceneTree)


# true once the prefetched sky is read (or none was asked for)
static func sky_ready() -> bool:
	return not SKY_READ.pending() or not _still_reading()


static var hold_sky := false   # prefetch_wait_check only: the sky read counts as still running


static func _still_reading() -> bool:
	return hold_sky or SKY_READ.reading()


var _sky_late: Array = []   # [sky material, path] while the prefetched sky is still being read (Artoo on PR 1445)


# the sky now if it can be had without waiting on a worker; null while the prefetch still reads it
static func _sky_texture_now(p: String) -> Texture2D:
	if SKY_READ.pending(p) and _still_reading():
		return null
	return SKY_READ.texture_now(p)


# the battle's start waits here, a frame at a time, for a sky still being read; false when the build was stopped
func _sky_wait(gen: int) -> bool:
	var deadline := Time.get_ticks_msec() + HULL_WORKER_LIMIT_MS
	while not _sky_late.is_empty():
		var p: String = _sky_late[1]
		if SKY_READ.pending(p) and _still_reading():
			if Time.get_ticks_msec() >= deadline:
				SKY_READ.retire(get_tree())
				_sky_late.clear()
				_load_worker_timeout("sky load " + p)
				return false
			await get_tree().process_frame
			if gen != _build_gen or not is_inside_tree():
				return false
			continue
		(_sky_late[0] as ShaderMaterial).set_shader_parameter("pano", SKY_READ.texture_now(p))
		_sky_late = []
	return true


static func drop_sky_pending() -> void:
	SKY_READ.clear_static()


var _bw_us := {}   # issue 1518: _build_world's parts (the [load] battle scene ready line)


func _build_world() -> void:
	var tw := Time.get_ticks_usec()
	env = Environment.new()
	var man := ShipView.manifest()
	var sky_res := str(man.get("sky", ""))
	if sky_res != "" and not SKY_READ.retired(sky_res) and ResourceLoader.exists(sky_res):
		# the dead-star sky (A3), mipmapped so the 8K star field does not alias into speckle, and kept dim and subtle
		var pano := ShaderMaterial.new()
		pano.shader = SKEEP.of(WORLD_SKY.PANORAMA_SKY)   # issue 1780: kept for the session, not compiled per battle
		_bw_us["sky shader"] = Time.get_ticks_usec() - tw
		tw = Time.get_ticks_usec()
		var sky_tex = _sky_texture_now(sky_res)
		_bw_us["sky read"] = Time.get_ticks_usec() - tw
		tw = Time.get_ticks_usec()
		pano.set_shader_parameter("pano", sky_tex)
		if sky_tex == null and SKY_READ.pending(sky_res):
			_sky_late = [pano, sky_res]   # still being read: _begin waits for it a frame at a time, under the cover
		if LOOK.fleet_lighting_enabled():
			pano.set_shader_parameter("sun_dir", LOOK.sun_direction())
			pano.set_shader_parameter("fleet_reflections", true)
			pano.set_shader_parameter("studio_enabled", not title_backdrop)
			pano.set_shader_parameter("fleet_reflections_v2", LOOK.ship_look_v2_enabled())   # issue 1777
			pano.set_shader_parameter("fleet_shade_floor", LOOK.shade_spec_floor())   # issue 3020 r2
		var sky := Sky.new()
		sky.sky_material = pano
		sky.radiance_size = Sky.RADIANCE_SIZE_256 if title_backdrop else WORLD_SKY.battle_radiance_size(str(args.get("quality", "max")))
		env.sky = sky
		if ResourceLoader.exists("res://world/world.gd") and not args.has("noworld"):
			# issue 1434 (LOAD17 and LOAD19: the title's first frame 720 to 800 ms in the draw, no pipelines): the world
			# replaces this sky with its own a few frames later (world.gd _make_sky, which turns the sky background on),
			# so this one is never drawn and its radiance never made; it only hands the world its panorama. The
			# background reflection follows the world's sky once it is up.
			env.background_mode = Environment.BG_COLOR
			env.background_color = Color(0.01, 0.012, 0.02)
			env.reflected_light_source = Environment.REFLECTION_SOURCE_BG
		else:
			env.background_mode = Environment.BG_SKY
			env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	else:
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color(0.01, 0.012, 0.02)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(1, 1, 1)
	env.ambient_light_energy = 0.5
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_white = 8.0
	env.glow_enabled = true
	env.glow_hdr_threshold = 0.8
	env.glow_intensity = 0.6
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	for lv in 7:
		env.set_glow_level(lv, [0.0, 0.6, 1.0, 0.5, 0.0, 0.0, 0.0][lv])
	_world_environment = WorldEnvironment.new()
	_world_environment.environment = env
	_death_dof = LOOK.post_fx_enabled("DOF")
	_lens_well = LOOK.post_fx_enabled("LENSING")
	_lens_shock = LOOK.post_fx_enabled("SHOCKWAVE")
	if _lens_well or _lens_shock:
		_battle_lens = BattleLens.new()
		_battle_lens.warm()
		var compositor := Compositor.new()
		compositor.compositor_effects = [_battle_lens]
		_world_environment.compositor = compositor
	add_child(_world_environment)
	_bw_us["environment"] = Time.get_ticks_usec() - tw
	tw = Time.get_ticks_usec()
	var key := DirectionalLight3D.new()
	key_light = key
	add_child(key)
	var fill := DirectionalLight3D.new()
	fill_light = fill
	add_child(fill)
	_bw_us["lights"] = Time.get_ticks_usec() - tw
	tw = Time.get_ticks_usec()
	_apply_quality(str(args.get("quality", "max")))
	_bw_us["quality"] = Time.get_ticks_usec() - tw
	tw = Time.get_ticks_usec()
	LOOK.apply(env, key, fill, {"quality": str(args.get("quality", "max")), "cinema": _cinema_enabled()})
	_ssil_weight = 1.0 if (_cinema_enabled() or (str(args.get("quality", "max")) == "max" and LOOK.perf_old("ssil"))) else 0.0
	key.directional_shadow_max_distance = 600.0
	_bw_us["look"] = Time.get_ticks_usec() - tw
	tw = Time.get_ticks_usec()
	board = Board.new()
	board.name = "Board"
	board.grid_button_enabled = false   # KEEL exposes the grid in the menu and on Z
	add_child(board)
	backdrop = Backdrop.new()
	backdrop.name = "Backdrop"
	add_child(backdrop)
	marker_root = Node3D.new()
	marker_root.name = "Markers"
	add_child(marker_root)
	fx = Fx.new()
	fx.name = "Fx"
	add_child(fx)
	_bw_us["board"] = Time.get_ticks_usec() - tw
	tw = Time.get_ticks_usec()
	# the G4 effects system (godot/fx/API.md) when it is in the build; the placeholder stays for anything it lacks
	if ResourceLoader.exists("res://fx/fx.gd") and not args.has("nofx"):
		gfx = load("res://fx/fx.gd").new()
		gfx.name = "GFx"
		add_child(gfx)
		gfx.torpedo_shot_down.connect(_on_torpedo_shot_down)
		gfx.pd_intercept_fired.connect(_on_pd_intercept_fired)
	cam = CamRig.new()
	cam.name = "Camera"
	cam.front_fill_distance = true
	cam.cinema_zoom_dof = _cinema_enabled() and LOOK.post_fx_enabled("DOF")
	add_child(cam)
	cam.current = true
	cam.manual_input.connect(_on_manual_camera)
	if _battle_lens != null:
		cam.pose_applied.connect(_step_battle_lens)
	if gfx != null and gfx.has_method("setup"):
		gfx.setup({"camera": cam, "quality": str(args.get("quality", "max")), "reduce_flashing": reduce_flashing, "shake": shake_scale, "unit": 1.0})
		gfx.reduce_motion = reduce_motion   # issue 1582: gentle wing dives, no bank
	_bw_us["effects and camera"] = Time.get_ticks_usec() - tw
	tw = Time.get_ticks_usec()
	_build_arrow()
	_bw_us["arrow"] = Time.get_ticks_usec() - tw


func _on_torpedo_shot_down(pos: Vector3) -> void:
	if sfx != null:
		sfx.play("evt_torp_intercept", {"pos": pos})


func _on_pd_intercept_fired(defender_id: String, muzzle: Vector3, release_at: float) -> void:
	if sfx == null or gfx == null or defender_id.is_empty() or not muzzle.is_finite() or not is_finite(release_at):
		return
	var u: Dictionary = VU.get(defender_id, {})
	if u.is_empty() or bool(u.get("dead", false)) or bool(u.get("fled", false)) or float(u.get("hp", 0.0)) <= 0.0:
		return
	var variant := FactionIds.stem(u.get("fac", ""))
	if variant.is_empty():
		return
	var delay := maxf(0.0, release_at - float(gfx.now))
	_at_fx(delay, func() -> void:
		if sfx != null:
			sfx.play("pd_spark_release", {"pos": muzzle, "gap_key": defender_id, "variant": variant}))


# the Graphics setting: max (everything but SSIL since issue 1262), high (no SSIL, smaller shadows), low (no MSAA, SSAO or volumetric haze)
var _ssil_weight := 0.0
var _ssr_close := false


func _cinema_enabled() -> bool:
	return not title_backdrop and str(args.get("quality", "max")) == "max" \
		and (_jt(args.get("cinema", false)) or OS.get_environment("VS_BATTLE_CINEMA") == "1")


static func sun_shadow_size(q: String) -> int:
	if q == "max": return 8192
	return 2048 if q == "low" else 4096


func _apply_quality(q: String) -> void:
	_shadow_low = q == "low"
	var vp := get_viewport()
	if title_backdrop and _vp_saved.is_empty():
		# issue 1434 (item 10): the backdrop shares the root viewport with the menu; stop_build() puts these back
		_vp_saved = {"msaa_3d": vp.msaa_3d, "screen_space_aa": vp.screen_space_aa, "use_taa": vp.use_taa}
	var aa_was := [vp.msaa_3d, vp.screen_space_aa, vp.use_taa]
	# LOAD34b: the backdrop's own 2X (from the menu's 4X) cost the next title draw 847 ms warm (render cpu 846 ms, no
	# pipelines: the render buffers and their passes made again), so the backdrop leaves the viewport's AA as the menu
	# had it (no write at all; Artoo on b21535a6), and stop_build still puts the saved state back
	if title_backdrop:
		RenderingServer.directional_shadow_atlas_set_size(sun_shadow_size(q), true)   # the rest of apply_quality_to
	else:
		apply_quality_to(vp, q, _jt(args.get("taa", false)), -1, str(args.get("battle_aa", "default")))
		LOOK.apply_roughness_limiter(q == "max")
	if aa_was != [vp.msaa_3d, vp.screen_space_aa, vp.use_taa]:
		SKEEP.event("viewport AA changed %s to %s" % [str(aa_was), str([vp.msaa_3d, vp.screen_space_aa, vp.use_taa])])


# Issue 1780: the Battle AA setting. "default" is today's game (MSAA by Graphics, optional TAA). "fsr2_native" and
# "fsr2_quality" draw the battle through Godot's FSR 2.2 (its own temporal AA) at scale 1.0 or 0.8, with MSAA, FXAA and
# TAA off. Forward+ only; elsewhere they fall back to the default.
const FSR2_AA := {"fsr2_native": 1.0, "fsr2_quality": 0.8}


static func apply_quality_to(vp: Viewport, q: String, taa: bool, msaa := -1, aa := "default") -> void:
	var fsr2 := FSR2_AA.has(aa) and RenderingServer.get_current_rendering_method() == "forward_plus"
	vp.msaa_3d = Viewport.MSAA_DISABLED if fsr2 else (LOOK.msaa_for_quality(q) if msaa < 0 else msaa as Viewport.MSAA)
	# issue 1437 (item 8): the whole AA state every time (the viewport is the game's own, shared by every later screen
	# and battle), so Low then Max no longer leaves FXAA on
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if q == "low" and not fsr2 else Viewport.SCREEN_SPACE_AA_DISABLED
	RenderingServer.directional_shadow_atlas_set_size(sun_shadow_size(q), true)
	# Temporal AA (settings, off by default as in the browser): Max and High only
	vp.use_taa = taa and q != "low" and not fsr2
	if fsr2:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
		vp.scaling_3d_scale = float(FSR2_AA[aa])
	elif vp.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2:
		restore_render_scale(vp)


# An FSR 2.2 battle leaves the shared viewport at the player's Render scale again (main.gd apply_render_scale).
static func restore_render_scale(vp: Viewport) -> void:
	var rs := float(Engine.get_meta("render_scale", 1.0))
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR if rs >= 1.0 else Viewport.SCALING_3D_MODE_FSR
	vp.scaling_3d_scale = rs


# Issue 1434: the title backdrop no longer sets its own anti-aliasing (item 10's 2X switch cost a whole title draw,
# LOAD34b); it draws with the viewport's AA as the menu had it.
var _vp_saved := {}
# Issue 1434: each _begin takes a build number; stop_build() (main.gd, leaving the title) moves it on, so a build still
# under way stops at its next frame and does no more work.
var _build_gen := 0


func stop_build() -> void:
	_build_gen += 1
	_retire_room_task()
	_retire_paint_prime()
	_retire_hull_analysis()
	_drop_staged_ship()
	_drop_warm_arc()
	_end_ssil_warm()
	stage.stop()
	A4P.retire_pending(get_instance_id())
	# Issue 4325: a left battle stays in the tree (park_stage, and main.gd _retire_battle until its slices), so nothing
	# else stops these before it is freed or used again.
	if is_instance_valid(board):
		board.retire_in_flight()
	if is_instance_valid(world) and world.has_method("stop_ship_debris"):
		world.stop_ship_debris()
	if not _vp_saved.is_empty():
		var vp := get_viewport()
		if vp != null:
			for k in _vp_saved:
				vp.set(k, _vp_saved[k])
		_vp_saved.clear()


# Issue 1780: volumetric fog only on a board with nebula or ion storm hexes, the only terrain that makes FogVolumes
# (world_living.gd _fog_patch). A clear board skips the froxel pass. Known before the world builds, so the fog
# setting (and its pipelines) never changes after the warm-up.
func _board_has_gas() -> bool:
	if api == null or not (_R().B is Dictionary): return true
	for t in (_R().B.get("terrain", {}) as Dictionary).values():
		if str(t) in ["neb", "storm"]: return true
	return false


func _post_quality(q: String) -> void:
	LIVING.apply_fog(self, env, cam.r, q, _board_has_gas())
	if q == "low":
		env.ssao_enabled = false
		env.ssil_enabled = false
		env.glow_enabled = true
	elif q == "high":
		env.ssil_enabled = false


func _build_arrow() -> void:
	# the facing arrow shown on a hovered gold hex (where the ship will end up and which way it will face)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for v in [Vector3(7.5, 0, 0), Vector3(-2.5, 0, 4.2), Vector3(0.5, 0, 0), Vector3(7.5, 0, 0), Vector3(0.5, 0, 0), Vector3(-2.5, 0, -4.2)]:
		st.add_vertex(v)
	arrow = MeshInstance3D.new()
	arrow.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(1.4, 1.1, 0.5, 0.9)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = true
	arrow.material_override = m
	arrow.visible = false
	arrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(arrow)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var sp := SphereMesh.new()
	sp.radius = 0.7
	sp.height = 1.4
	sp.radial_segments = 8
	sp.rings = 4
	mm.mesh = sp
	mm.instance_count = 0
	path_dots = MultiMeshInstance3D.new()
	path_dots.multimesh = mm
	var dm := StandardMaterial3D.new()
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dm.albedo_color = Color(1.2, 0.95, 0.45)
	path_dots.material_override = dm
	path_dots.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(path_dots)
	path_line = MeshInstance3D.new()
	path_line.material_override = Board.LS.material()   # issue 1374: the shared line style
	path_line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(path_line)


# A sector 1 fight like the campaign's first battles (Vex's starting fleet against a sector 1 Hegemony or Corsair group),
# or a fixed test battle with --scenario. The campaign (godot/main) calls start_battle instead.
func start_default() -> void:
	var seed := int(args.get("seed", randi() % 1000000 + 1))
	if args.has("scenario") and not FileAccess.file_exists("res://rules/test/scenarios.json"):
		# an exported build has no test folders: play the default battle instead of halting
		push_warning("--scenario needs res://rules/test/scenarios.json (not in an exported build); playing the default battle")
		args.erase("scenario")
	if args.has("scenario"):
		var a = API.new()
		var e: String = a.load_rules()
		if e != "":
			_stop_before_battle(e)
			return
		a.interactive_deployment = not bot and not showcase
		a.structured_events = true
		a.new_battle_scenario(str(args["scenario"]), seed if args.has("seed") else -1)
		a.set_undo(true)   # issue 1450: a test battle played in the scene can take moves back like any other
		begin_with(a)
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var fac := FactionIds.canon(args.get("fac", ["meridian", "hullbreakers"][rng.randi() % 2]))
	var groups := {"meridian": [["h_interdictor", "h_picket", "h_picket"], ["h_interdictor", "h_picket", "h_picket", "h_picket"], ["h_interdictor", "h_interdictor", "h_picket"]],
		"hullbreakers": [["c_marauder", "c_raider", "c_raider"], ["c_reaver", "c_reaver", "c_raider"], ["c_reaver", "c_raider", "c_raider", "c_raider"]]}
	var maps := ["open", "belt", "station", "planet", "storm", "graveyard"]
	var g: Array = groups.get(fac, groups["meridian"])[rng.randi() % 3]
	var sc := {"seed": seed, "sector": 1, "admiral": "vex", "fleet": ["penitent", "harrow", "warden"], "fac": fac,
		"obj": "rout", "shape": "open", "map": str(args.get("map", maps[rng.randi() % maps.size()])), "dep": "line", "kind": "battle", "undo": true}
	# The enemy fleet is rolled during scenario setup, before _begin applies the scene settings.
	if ai_level in ["standard", "veteran"]:
		sc["ai"] = ai_level
	# #271 HUD captures (docs/shots/ui_redesign/build/CAPTURES.md): --fleet-size N repeats the default trio to N ships (the
	# 20-ship fleet list); --ui-demo adds a Hunter (Hegemony, built like test scenario s38 with current names) and Heat 3 (Hunted, Vengeful
	# flagships), so every block of the shell has real rules state to show
	if args.has("fleet-size"):
		var base_f: Array = sc["fleet"]
		var nf: Array = []
		for i in clampi(int(args["fleet-size"]), 1, 24):
			nf.append(base_f[i % base_f.size()])
		sc["fleet"] = nf
	if args.has("fleet"):
		sc["fleet"] = Array(str(args["fleet"]).split(","))   # issue 1589 captures: e.g. a Glasswright fleet (with --admiral aelith)
	if args.has("admiral"):
		sc["admiral"] = str(args["admiral"])
	if args.has("obj"):
		sc["obj"] = str(args["obj"])   # e.g. ambush: the fleets start inside gun reach (the Fire odds show in round 1)
		if sc["obj"] == "ambush":
			sc["dep"] = "ambush"
	if args.has("ui-demo"):
		sc["fac"] = "meridian"
		sc["hunter"] = {"name": "Petra Valk", "title": "Fleet Marshal", "fac": "meridian", "weak": ["anchor", "flank"], "adapt": ["formation", "pd"], "scars": 0,
			"persona": "methodical", "traits": ["artillery", "gunnery"], "g": "f", "revealed": ["flank"]}
		sc["heat"] = ["h_hunted", "h_flag"]
	# the game's own sector 1 fleet generation when the rules have it, else a fixed sector 1 group
	start_scenario(sc)


func start_scenario(sc: Dictionary) -> void:
	var a = API.new()
	var e: String = a.load_rules()
	if e != "":
		_stop_before_battle(e)
		return
	a.interactive_deployment = not bot and not showcase
	a.structured_events = true
	a.new_battle_scenario(sc, int(sc.get("seed", 1)))
	battle_cfg = sc
	begin_with(a)


# From the campaign: run = the campaign run dictionary, cfg = the battle config (API.md new_battle).
func start_battle(run: Dictionary, cfg: Dictionary) -> void:
	var a = API.new()
	var e: String = a.load_rules()
	if e != "":
		_stop_before_battle(e)
		return
	a.interactive_deployment = not bot and not showcase
	a.structured_events = true
	a.new_battle(run, cfg)
	battle_cfg = cfg
	begin_with(a)


# A battle with its rules initialized, including one handed over by the campaign.
func begin_with(a) -> void:
	_note_report_seed(a)
	if LoadClock.on and not title_backdrop and not showcase:
		LoadClock.mark("rules_ready")
		_clock_workload(a)
	if a.phase == "halted":
		_stop_before_battle(str(a.halted))
		return
	_clear_comms()
	_flag_hull_warned = false
	if a.phase == "deployment":
		_deployment_api = a
		cam.keyboard_enabled = false
		hud.hide_end()
		hud.hide_menu()
		if hud.log_open:
			hud.toggle_log()
		hud.hide_tipcard()
		hud.set_playing(false)
		if LoadClock.on and not title_backdrop and not showcase:
			LoadClock.mark("picker_shown")   # issue 3010: the player's skill pick is not load time
		_show_skill_picker()
	else:
		_begin(a)


# issue 3010: what this battle loads (seed, map, every ship), so the timing report compares like with like
func _clock_workload(a) -> void:
	var v = a.view() if a != null and a.has_method("view") else null
	var ships: Array = []
	if v is Dictionary:
		for u in v.get("units", []):
			ships.append("%s %s %s" % [str(u.get("side", "")), str(u.get("fac", "")), str(u.get("cls", ""))])
	ships.sort()
	LoadClock.note("workload", {"seed": _report_seed, "map": str(battle_cfg.get("map", "")), "ships": ships,
		"terrain": (v.get("terrain", {}) as Dictionary).size() if v is Dictionary and v.get("terrain") is Dictionary else 0})


# true when a battle view has station terrain or a station hole (the board then draws station_T2)
static func _has_station(v: Dictionary) -> bool:
	var t = v.get("terrain", {})
	if t is Dictionary and "station" in (t as Dictionary).values():
		return true
	var m = v.get("map", {})
	if m is Dictionary:
		for h in m.get("holes", []):
			if h is Dictionary and str(h.get("kind", "")) == "station":
				return true
	return false


func _begin(a) -> void:
	_reset_battle_lens()
	var replacing := api != null
	if stage_mode:
		stage_battles += 1   # issue 3055: battle 2 and later on the stage may skip the warm-ups it already did
	var keep_hull_stock := stage_mode and not args.has("stage-full-warm")
	if gfx != null:
		gfx.stage_hull_stock = keep_hull_stock
	board.stage_hulk_stock = keep_hull_stock
	_gen += 1   # issue 1433: work still awaiting from the last battle on this node is stale now
	_blast_outline([])
	_blast_shooter = {}
	_clear_comms()
	if _cinematic_mode:   # issue 4407: a battle begun straight over this one starts with its HUD up
		_cinematic_mode = false
		hud.set_cinematic_mode(false)
		_apply_overlays()
	_clear_queued_inputs()
	_api_join()
	_join_think()
	retiring = false
	opening = false
	_opening_live = false
	relay_glided = false
	_skipped_camera_kinds.clear()
	_acting = ""
	_shot_cut_timer = null
	cam_director.reset()
	_reset_batch_callouts()
	_cine_release()
	_end_enemy_follow()
	_clear_target_silhouette()
	_threat_version = -1
	_ghost_threat = {}; _rest_threat = {}
	_arrival_ver = -1
	_pursuit.clear()
	_threat_one_ver = -1
	api = a
	if api != null and "structured_events" in api:
		api.structured_events = true
	_note_report_seed(a)
	_sync_handoff()
	last_progress = Time.get_ticks_msec() / 1000.0
	_last_watch = last_progress
	_retire_room_task()
	_retire_hull_analysis()
	_drop_staged_ship()
	_build_gen += 1
	_drop_warm_arc()
	_end_ssil_warm()
	var gen := _build_gen
	load_phase = "start"
	warming = true
	add_to_group("battle_loading")   # issue 1434: world bakes keep their disk writes until no battle is loading
	hud.loading(true)
	var sliced := _sliced()
	if sliced:
		stage.start(self)   # a no-op when _ready already started it; a battle begun again on this node starts it here
	var v0 = api.view()
	var obj0 = v0.get("obj") if v0 is Dictionary else null
	# Issue 3212 (and PR 1698 / hold_beacon_check): Godot's headless dummy renderer uses non-thread-safe
	# TextureStorage and MeshStorage RID owners, so threaded scene loads race main-thread textures/meshes
	# (texture_2d_initialize: Parameter "t" is null). Keep beacon and station loads on the main thread headless.
	var prop_owner := get_instance_id()
	A4P.retire_pending(prop_owner)
	if DisplayServer.get_name() != "headless":
		if obj0 is Dictionary and str(obj0.get("type", "")) == "hold":
			A4P.prefetch_beacon(prop_owner)   # issue 1536 (PR 1561 review): the relay beacon reads on a worker while the cover shows
		# PR 1772 (Fable, item 2): station_T2 reads on a worker too when the board has station hexes or a station hole
		if v0 is Dictionary and _has_station(v0):
			# the big cluster draws station_T2, smaller clusters and holes the outpost (issue 1791)
			var spots := A4P.station_spots(v0)
			A4P.prefetch_station(spots.x == 1, spots.y == 1, prop_owner)
	if gfx != null:
		gfx.defer_initial_cuts = sliced
		if "passive" in gfx:
			gfx.passive = title_backdrop   # issue 1434: the backdrop takes no death cuts
		if "defer_shields" in gfx:
			gfx.defer_shields = gfx.defer_initial_cuts   # issue 1434: shields wait for prepare_battle_hulls, sliced
		if "async_shield_skins" in gfx:
			gfx.async_shield_skins = bot and not sliced   # issue 3197: no shield skin bake on the main thread in a bot run
		if "warmup_batch" in gfx:
			gfx.warmup_batch = 2 if gfx.defer_initial_cuts else 0   # issue 1434: warm pipelines a few per frame (LOAD20: 4 cost up to 0.8 s)
	# Neon (PR 1776 review, item 1): maps a freed title showcase, sector map or earlier battle left waiting would run
	# ahead of this battle's board planet; drop them before the frames below let the bake worker take one
	if ResourceLoader.exists("res://world/world_bake.gd"):
		load("res://world/world_bake.gd").drop_waiting(get_tree())
	var pre := {}   # issue 1434 (LOAD29): the start's own steps, kept in begin_us
	if sliced:
		# issue 1434: the hull files start loading on worker threads now, while the board and the world are built
		var tp := Time.get_ticks_usec()
		_preload_hulls(a.view())
		if stage_mode and stage_battles > 1 and not _stage_models.is_empty():
			_start_inst(v0.get("units", []), 0)   # imported repeat models can instantiate while the board and world build
		pre["preload_hulls"] = Time.get_ticks_usec() - tp
		await get_tree().process_frame
		await get_tree().process_frame
		if gen != _build_gen:
			return
	var ts := Time.get_ticks_usec()
	if not await _sky_wait(gen):
		return
	pre["sky_wait"] = Time.get_ticks_usec() - ts
	var tb0 := Time.get_ticks_usec()
	begin_us = pre
	TBL = _api_tables()
	_read_boss_effects()
	begin_us["tables"] = Time.get_ticks_usec() - tb0
	if ai_level != "":
		_api_set_ai(ai_level)
	PACE = TBL.get("PACE", {})
	boss_fight = _api_is_boss_battle()
	_vault_boss_fight = boss_fight and _api_battle_kind() != "boss"
	finale_fight = _api_battle_finale()
	ended = false
	if replacing:
		busy = false   # The old runner no longer owns this flag once its generation changes.
		skip = false
		burns_live = 0
		move_aim.clear()
	_rules_halt_shown = false
	board.set_process_unhandled_input(false)   # issue 1454 KEY-1: battle.gd routes vs_tactical_grid via InputMap (and dev F8)
	result = {}
	errors.clear()
	bot_ab.clear()
	bot_moved.clear()
	bot_tried.clear()
	bot_cmd_used = false
	roles_opened = false
	_round_pending = false
	round_saved = 0
	round_on_disk = 0
	t_start = Time.get_ticks_msec() / 1000.0
	last_progress = t_start
	for id in views:
		(views[id] as Node).queue_free()
	views.clear()
	_wing_due.clear()
	wrecked.clear()
	wreck_bows.clear()
	disp.clear()
	_disp_gen += 1
	regen_unlocks.clear()
	batches.clear()
	_watch_last = {}
	_plan_last = {}
	_watch_hold = false
	_blast_lock_sig = ""; _batch_skipped = false; _announce_sync_lock = false; _nova_empty = false
	fx.clear()
	hud.hide_end()
	sel = ""
	inspect = ""
	armed = -1
	_plan_clear()
	up_idx = -1
	ending = false
	arrived.clear()
	tail_round = -1
	chime_round = -1
	plog = PlayLog.new()
	tip_pending = ""
	tip_current = ""
	tip_dismissed.clear()
	tip_slot = ""
	tip_shown_slots.clear()
	tip_card_slot = ""
	tip_card_old = false
	_station_fell_at = -1.0
	tip_handed = false
	tip_enemy_done = false
	tip_shot = false
	_tip_clear_hesitation(false)
	_free_tip_pulse_panel()
	hud.hide_tipcard()
	adaptation_heard = false
	_ghost_clear()
	begin_us["reset"] = Time.get_ticks_usec() - tb0 - int(begin_us["tables"])
	var tb1 := Time.get_ticks_usec()
	board.props_world = ResourceLoader.exists("res://world/world.gd") and not args.has("noworld")
	board.title_backdrop = title_backdrop   # issue 1434 (LOAD32): no 8K planet upload behind the title menu
	if key_light != null:
		board.sun_dir = key_light.global_transform.basis.z   # a directional light shines along its -Z: the sun is +Z
	var saved_wrecks := _saved_wreck_footprints(v0)
	await board.build(api, sliced, saved_wrecks)   # issue 1434: sliced, the board's steps take a frame each
	if gen != _build_gen:
		return
	cam.bounds = board.bounds()
	begin_us["board"] = Time.get_ticks_usec() - tb1
	for k in board.build_us:
		begin_us["board:" + str(k)] = board.build_us[k]
	if sliced:
		load_phase = "board_build"
		await get_tree().process_frame   # issue 1434 (LOAD6: start to board 1.4 to 1.6 s): the board, then the look
		if gen != _build_gen:
			return
	_post_quality(str(args.get("quality", "max")))
	if sliced:
		load_phase = "board"
		await get_tree().process_frame   # issue 1434: the board's frame, then the world's steps
		if gen != _build_gen:
			return
	if world != null:
		world.queue_free()
		world = null
	if board.props_world:
		# G4's world: sky and nebula per enemy faction, planet, dead star, asteroid blockers, debris, nebula, dressing
		world = load("res://world/world.gd").new()
		world.name = "World"
		add_child(world)
		var pano = null
		if env.sky != null and env.sky.sky_material is ShaderMaterial:
			pano = (env.sky.sky_material as ShaderMaterial).get_shader_parameter("pano")
		var vb: Dictionary = api.view()
		var wi: Dictionary = api.world_info()
		var world_opts := {"biome": wi.get("biome", {}) if wi.get("biome") is Dictionary else {}, "fac": _enemy_fac_of(vb), "hex_world": board.hex_world, "camera": cam, "environment": env,
			"quality": str(args.get("quality", "max")), "cinema": _cinema_enabled(), "pano": pano, "seed": int(wi.get("seed", 1)) if wi.get("seed") != null else 1, "finale": finale_fight,
			"nebula_wake": args.has("nebula-wake") or str(args.get("nebula_wake", "false")) == "true"}
		world_opts["title_backdrop"] = title_backdrop
		world_opts["legacy_sky_control"] = args.has("legacy-sky-control")
		world_opts["key_light"] = key_light
		world_opts["reduce_motion"] = reduce_motion
		world_opts["reduce_flashing"] = reduce_flashing
		# Title bakes stay half-size and ephemeral. Their legacy sky ignores
		# set_sky_accessibility, so opt into the configurable sky at build time.
		if title_backdrop:
			world_opts["sky_preview"] = _title_sky_options()
		# The campaign passes a stage separately from its shared, stable bake setting.
		world_opts["sky_stage"] = args.get("sky_stage", battle_cfg.get("sector", _R().RUN.get("sector", 1)))
		if args.has("sector_setting"): world_opts["sector_setting"] = args["sector_setting"]
		if args.get("stop") is Dictionary: world_opts["stop"] = args["stop"]   # issue 1272: the stop's sky mood
		if stage_mode and not args.has("stage-full-warm"):
			# Render resources only. The world, its lights, animation clocks and encounter nodes are always new.
			world.rock_stock = _stage_rock_stock
			var setup := world_opts.duplicate()
			for ref in ["camera", "environment", "hex_world", "key_light", "pano"]:
				setup.erase(ref)
			var places: Array = []
			for unit in vb.get("units", []):
				places.append(Vector2i(unit["q"], unit["r"]))
			_world_key = var_to_bytes([setup, vb.get("map"), vb.get("terrain"), places, cam.bounds])
			world.repeat_layout = _world_key == _stage_world_key and not args.has("stage-full-warm")
			LoadClock.note("world_layout_repeated", world.repeat_layout)
		if sliced:
			# issue 1434 (LOAD5: one 1.5 to 2 s frame between the cover and the ships): the world builds over a few frames
			load_phase = "world_build"
			world.slice_yield = true
			var wnode = world
			await world.build(vb, world_opts)
			if not is_instance_valid(wnode) or gen != _build_gen:
				return
			wnode.slice_yield = false
		else:
			world.build(vb, world_opts)
		for c in backdrop.get_children():
			c.queue_free()
	else:
		backdrop.build(cam.bounds, env)
	var grade_region := "frontier"
	if world != null:
		grade_region = "deadstar" if world.setting["deadstar"] else str(world.setting["region"])
	LOOK.battle_grade(env, grade_region)
	_smoke_sun()   # issue 4205: lit smoke takes this board's sun
	V = api.view()
	_v_rev += 1
	# Issue 2466: apply SSR before ship warm-up so the warm viewport matches the live battle pass.
	_ssr_close = _cinema_enabled() and cam != null and LOOK.cinema_ssr_close(cam.eased_radius(), false)
	LOOK.battle_ssr(env, str(args.get("quality", "max")), V.get("units", []), _cinema_enabled(), _ssr_close)
	_index_view()
	if sliced:
		load_phase = "ships"
		var built: bool = await _make_views_sliced(gen)
		if not built:
			return
		load_phase = "after_ships"
		await get_tree().process_frame
		if gen != _build_gen:
			return
	else:
		for u in V["units"]:
			_make_view(u)
	_sync(V)
	for id: String in saved_wrecks:
		var feet: Array[Vector2i] = saved_wrecks[id]
		wrecked[id] = feet[0]
		if feet.size() > 1:
			wreck_bows[id] = feet[1]
	# LOAD39: a cold lit proxy for the first painted hull chunk stalled the title draw for 1.9 s.
	# Keep the world's existing wreck kit behind the live menu. Only battles and their previews
	# upgrade those slots to cut hull meshes, with the normal load cover and pipeline warm-up.
	_fixed_objective = _fixed_objective_point()
	if world != null and not title_backdrop:
		var debris_reader := _debris_array_reader()
		if sliced and world.has_method("use_ship_debris_sliced"):
			var debris_check := func() -> bool:
				await get_tree().process_frame
				return gen == _build_gen and is_inside_tree()
			await world.use_ship_debris_sliced(views.values(), debris_check, debris_reader)
			if gen != _build_gen:
				return
		else:
			world.use_ship_debris(views.values(), debris_reader)
	# open on your fleet, looking toward the enemy (the browser game's camera starts over the player's side)
	var hv: Dictionary = board.home_view(V["units"])   # shared with the Hold relay beacon's placement (issue 1536)
	cam.home = hv["target"]
	cam.reset_view()
	cam.home_r = hv["r"]
	cam.r = cam.home_r
	cam.snap()
	hud.log_text.clear()
	var F = {}
	var ne := 0
	for u in V["units"]:
		if u["side"] == "enemy" and not u["squadron"]:
			ne += 1
	_log("Contact: %s. %d ship%s on the scanners." % [str(F.get("n", _enemy_fac())), ne, "s" if ne > 1 else ""], "s")
	var well = api.world_info().get("well")
	if well is Dictionary or (well is bool and well):
		_log("The %s warps this field. Ships that start a turn near it get +1 movement from the slingshot, but it drags close ships inward and tears at any hull on its rim." % _R().dead_star_name(_R().RUN, true), "s")
	batches.append({"events": api.take_events(), "view": api.view()})
	if not showcase:
		sfx.ambient_start()
		if well is Dictionary or (well is bool and well):
			sfx.terrain_bed("evt_gravity_well")
		var terrain: Array = (V.get("terrain", {}) as Dictionary).values()
		if "neb" in terrain or "storm" in terrain:
			sfx.terrain_bed("evt_nebula_bed")
	_refresh_ui()
	_legend()
	# story hook (story stream, godot/story/README.md): admiral, enemy flagship and Hunter lines in the battle log
	voice = null
	var opening_hail := ""
	if not bot and not showcase and ResourceLoader.exists("res://story/battle_voice.gd"):
		voice = load("res://story/battle_voice.gd").new()
		if voice.has_method("setup_from_api"):
			voice.setup_from_api(api, V)
		else:
			voice.setup_from_rules(_R(), V)  # until the story layer reads battle_api.gd (setup_from_api)
		var opening_lines: Array = voice.opening()
		if not _merge_hunter_opening(opening_lines):
			for l in opening_lines:
				hud.add_log(l["text"], l["kind"])
				recording_cue.emit("voice", l["text"])
				if l.get("who") == "admiral":
					opening_hail = str(l["text"])
	var adm := _api_admiral()
	if ResourceLoader.exists("res://portraits/portraits.gd") and adm != "":
		var A = TBL.get("ADMIRALS", {}).get(adm, {})
		hud.set_crest(load("res://portraits/portraits.gd").crest(adm), str(A.get("n", adm)) if A is Dictionary else adm)
	# The opening board is already final. Let the threat worker use the cover time instead of starting after the round
	# banner (issue 4325: the stage's first battle too). Fetch the other rules data first so loading does not join that worker.
	var prefetch_threat := stage_mode and not bot and not showcase and not title_backdrop
	var arrivals: Array = []
	if DisplayServer.get_name() != "headless" and not title_backdrop and api.has_method("arrival_previews"):
		arrivals = api.arrival_previews()
	var story_lines: Array = _R().storyModifierLines() if prefetch_threat else []
	_prepare_opening_threat()
	await _warmup(gen, arrivals, prefetch_threat)
	if gen != _build_gen:
		return
	var live_us := _live_cpu_start()
	if music != null:
		var pf := "sunward"
		for u in V["units"]:
			if u["side"] == "player":
				pf = str(u["fac"])
				break
		music.play_battle(pf, _enemy_fac(), boss_fight)
	if showcase:
		# the fleets hold their line; the camera drifts round the board from high up, as the browser's title does
		# no board grid behind the menu (the hex fills and outlines), only the ships, rocks and sky; framed low and close
		# on your line with the enemy beyond it
		board.fills.visible = false
		board.rings.visible = false
		if board.relay_label != null:
			board.relay_label.visible = false   # no board marks behind the menu
		cam.reset_view()
		cam.t = cam.home
		cam.r = clampf(cam.home_r * 0.95, 120.0, 210.0)
		cam.b = 1.05
		for id in views:
			for n in [views[id].ring, views[id].marker, views[id].critical_mark]:
				if n != null:
					n.visible = false
		showcase_ready = true
		remove_from_group("battle_loading")
		return
	_clock_opening = LoadClock.active and not title_backdrop
	if _clock_opening: LoadClock.mark("opening_setup")
	if opening_hail != "":
		_comms_hail(opening_hail)
	if not bot and not args.has("shots") and not args.has("breach-shots"):
		_start_opening()
	if not prefetch_threat:
		story_lines = _R().storyModifierLines()
	if not story_lines.is_empty(): hud.toast(" ".join(PackedStringArray(story_lines)))
	_live_cpu_end(live_us, "battle_start")
	if not busy:
		_runner()


# F1 (R62, battles start zoomed out): the opening beat. After the warm-up the camera frames both fleets and the objective
# inside the part of the screen the panels leave clear, holds about 1.75 s (or until the first key or click), then rests
# between the two fleets. The first hand-over happens underneath; only its framing waits for the beat to end.
# the clear part of the screen: right of the fleet list, left of the info panel, under the top bar, above the card
const OPEN_FRAME := [0.16, 0.13, 0.80, 0.80]
const OPEN_HOLD := 1.75
const RELAY_GLIDE := 1.2      # Council item 23: the one glide to the relay in a Hold battle's opening beat
const RELAY_HOLD := 1.0       # then it rests on the relay this long before the hand-over glide
var opening := false
var _opening_live := false    # true only while _start_opening() owns the opening camera beat
var _clock_opening := false
var relay_glided := false     # the trace: this battle's opening glided to the relay
var opening_framed := false   # every ship and objective hex fitted in the clear part of the screen (for the trace)


func _opening_points() -> Array:
	var pts: Array = []
	for u in V["units"]:
		if not u["dead"]:
			for h in u.get("foot", [u]):
				pts.append(board.hex_world(h.q, h.r))
	var keys: Array = board.zone_of.keys()
	for k in V.get("terrain", {}):
		if str(V["terrain"][k]) == "station":
			keys.append(k)
	var rh = _relay_hex()
	if rh != null:
		keys.append(board.key(rh.x, rh.y))   # Council item 23: the relay is an objective hex too
	for k in keys:
		var qr: PackedStringArray = str(k).split(",")
		if qr.size() == 2:
			pts.append(board.hex_world(float(qr[0]), float(qr[1])))
	if _fixed_objective != Vector3.INF:
		pts.append(_fixed_objective)
	return pts


func _fits_open(pts: Array, regions: Array[Rect2]) -> bool:
	for p in pts:
		if not cam.sees_clear(p, regions):
			return false
	return true


func _start_opening() -> void:
	var pts := _opening_points()
	if pts.is_empty():
		return
	var lo: Vector3 = pts[0]
	var hi: Vector3 = pts[0]
	for p in pts:
		lo = Vector3(minf(lo.x, p.x), 0, minf(lo.z, p.z))
		hi = Vector3(maxf(hi.x, p.x), 0, maxf(hi.z, p.z))
	cam.reset_view()
	cam.t = (lo + hi) * 0.5
	cam.r = cam.home_r
	cam.snap()
	var vs := get_viewport().get_visible_rect().size
	var frame: Dictionary = hud.battle_frame(true)
	var opening_area := Rect2(vs * Vector2(OPEN_FRAME[0], OPEN_FRAME[1]),
		vs * Vector2(OPEN_FRAME[2] - OPEN_FRAME[0], OPEN_FRAME[3] - OPEN_FRAME[1]))
	var regions := CamRig.clear_regions(opening_area.intersection(frame.area), frame.covers)
	var cap := maxf(cam.bounds.x, cam.bounds.y) * 3.0
	var well: Vector3 = world.well_position() if world != null else Vector3.INF
	var anchor := Vector2.ZERO
	if well.is_finite():
		pts.append_array(world.well_frame_points(cam))
		var area := opening_area.intersection(frame.area)
		var third := 1.0 / 3.0 if well.x < cam.t.x else 2.0 / 3.0
		anchor = area.position + area.size * Vector2(third, 0.58)
		cap = CamRig.MAX_ZOOM_RADIUS
	for i in 30:
		if well.is_finite():
			cam.frame_well(well, anchor)
		if _fits_open(pts, regions) or cam.r >= cap:
			break
		cam.r = minf(cam.r * 1.08, cap)
		cam.snap()
	opening_framed = _fits_open(pts, regions)
	opening = true
	_opening_live = true
	var g := _gen
	var tm := get_tree().create_timer(OPEN_HOLD, false)
	while opening and not quitting and is_inside_tree() and tm.time_left > 0.0:
		await get_tree().process_frame
		if _stale(g):
			return
	# Council item 23 (issue 1403): a Hold battle glides once to the relay, still inside the opening beat (a key or a click
	# ends it as before), then on to the ship that is up
	var rh = _relay_hex()
	if opening and rh != null and not quitting and is_inside_tree() and is_instance_valid(cam):
		relay_glided = true
		cam.glide(board.hex_world(rh.x, rh.y), RELAY_GLIDE, cam.home_r)
		tm = get_tree().create_timer(RELAY_GLIDE + RELAY_HOLD, false)
		while opening and not quitting and is_inside_tree() and tm.time_left > 0.0:
			await get_tree().process_frame
			if _stale(g):
				return
	_end_opening()


func _end_opening() -> void:
	if not opening:
		return
	_clear_rev_buffer()
	opening = false
	_opening_live = false
	# Standalone quit frees the camera and ships before the battle itself exits.
	if quitting or retiring or not is_inside_tree() or is_queued_for_deletion() or not is_instance_valid(cam):
		return
	cam.glide(_fleet_midpoint(), 1.4, cam.home_r)
	if _follow_ship != "":
		_follow_enemy_activation(_follow_ship)
	else:
		_frame_planning()


func _fleet_midpoint() -> Vector3:
	var player := Vector3.ZERO
	var enemy := Vector3.ZERO
	var np := 0
	var ne := 0
	for u in V.get("units", []):
		if u["squadron"] or u["dead"]:
			continue
		var p: Vector3 = board.hex_world(u["q"], u["r"])
		var foot: Array = u.get("foot", [u])
		if foot.size() > 1:
			p = p.lerp(board.hex_world(foot[1].q, foot[1].r), 0.5)
		if u["side"] == "player":
			player += p
			np += 1
		else:
			enemy += p
			ne += 1
	if np == 0 or ne == 0:
		return cam.home
	return (player / float(np) + enemy / float(ne)) * 0.5


# Loading-screen warm-up (Muse shipping review): compile every pipeline the battle will use before play starts, so the
# first lance or explosion never hitches: every hull in view for a few frames (camera pulled back over the whole
# board), then G4's fx.warmup draws each effect material once in this battle's own environment. The pipeline
# compilations that still happen during play are counted (Performance PIPELINE_COMPILATIONS_DRAW) and reported.
var pipe_base := -1
var pipe_base_surface_mesh := -1
var cover_drop_us := -1


func _pipe_count() -> int:
	var n := 0
	for m in ["PIPELINE_COMPILATIONS_DRAW", "PIPELINE_COMPILATIONS_SPECIALIZATION"]:
		if ClassDB.class_has_integer_constant("Performance", m):
			n += int(Performance.get_monitor(ClassDB.class_get_integer_constant("Performance", m)))
	return n


# What load_screen.gd pipelines() counts: these and the 2D ones.
func _cover_pipes() -> int:
	return _pipe_count() + int(Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_CANVAS))


func _pipe_surface_mesh_count() -> int:
	var n := 0
	for m in ["PIPELINE_COMPILATIONS_SURFACE", "PIPELINE_COMPILATIONS_MESH"]:
		if ClassDB.class_has_integer_constant("Performance", m):
			n += int(Performance.get_monitor(ClassDB.class_get_integer_constant("Performance", m)))
	return n


var warming := false
const ArrivalWarm := preload("res://render/arrival_warm.gd")
const STAGE_WARM := preload("res://fx/fx_stage_warm.gd")   # issue 3990: the kept stage's warm delta
const SKEEP := preload("res://render/shader_keep.gd")   # issue 1434: render events for the load bench
const A4P := preload("res://assets/ships/a4_props.gd")   # issue 1536: the Hold relay beacon prefetch
var arrival_warm = null   # issue 1289: the hidden copies of the hulls that arrive mid-battle (render/arrival_warm.gd)


# issue 1434: what the load is doing now (bench/load_1434.gd names the phase of the worst frame under the cover)
var load_phase := "":
	set(v):
		if v != load_phase:
			last_progress = Time.get_ticks_msec() / 1000.0   # issue 4274: a load that reaches its next phase is moving
		load_phase = v
		if LoadClock.on and v != "" and not title_backdrop and not showcase:
			LoadClock.mark(v)   # issue 3010: each load phase is a stage of the click-to-first-order clock
var stage := StageIn.new()   # issue 1434 (LOAD22): holds each new mesh's first draw until the load gives it back
var _staged_ship: ShipView   # not owned by the tree until its final surface materials are warm
var _warm_arc: MeshInstance3D
var _ssil_warm_saved: Dictionary = {}
var _ssil_warm_gen := -1


func _drop_staged_ship() -> void:
	if is_instance_valid(_staged_ship):
		MESH_RETIRE.detach_tree(_staged_ship)
		_staged_ship.free()
	_staged_ship = null


func _drop_warm_arc() -> void:
	if is_instance_valid(_warm_arc):
		_warm_arc.hide()
		_warm_arc.queue_free()
	_warm_arc = null


func _end_ssil_warm() -> void:
	if _ssil_warm_saved.is_empty():
		return
	var saved := _ssil_warm_saved
	_ssil_warm_saved = {}
	_ssil_warm_gen = -1
	LOOK.warm_ssil_end(env, saved)


# Issue 3038: where prepare_hulls spent its time, by step (wall ms and frames), one console line per battle
var prep_clock := {}
func _print_prep_clock() -> void:
	if gfx == null or not (gfx.get("prep_clock") is Dictionary):
		return
	prep_clock = (gfx.prep_clock as Dictionary).duplicate()
	var parts: Array = []
	for step in ["adapters", "shields", "pilot_cards", "surfaces", "skins", "cuts", "pieces"]:
		if prep_clock.has(step):
			parts.append("%s %.0f ms/%d frames" % [step, int(prep_clock[step]) / 1000.0, int(prep_clock.get("frames:" + step, 0))])
	print("[load] prepare_hulls steps%s: %s" % [" (title backdrop)" if title_backdrop else "", ", ".join(parts)])
	if LoadClock.on and not title_backdrop and not showcase:
		LoadClock.note("prep_steps_us", prep_clock.duplicate())   # issue 3038: the hull prep's own steps in the load clock log
		LoadClock.note("stage_cut_hits", int(gfx.installs.get("stage cut reused", 0)))
		LoadClock.note("stage_cut_changed", {"inputs": gfx.installs.get("stage cut changed inputs", 0),
			"paint": gfx.installs.get("stage cut changed paint", 0)})


# --sliced-load: the windowed path in a headless check (main/test/showcase_quiet_check.gd)
func _sliced() -> bool:
	return DisplayServer.get_name() != "headless" or args.has("sliced-load")
var begin_us := {}   # issue 1434 (LOAD9: start to board 1 to 3 s of process step): _begin's parts before the board's frame
const SETTLE_HOME_FRAMES := 4   # issue 4312: the opening view draws at least this often before the cover drops
const SETTLE_SLOW_MS := 100   # main/load_screen.gd settle(): a frame this long starts the quiet over


# Issue 4312: the quiet the cover waits for, counted while other covered frames draw. done[0] turns true at its end.
static func _settle_into(tree: SceneTree, warmed_new: bool, done: Array) -> void:
	await load("res://main/load_screen.gd").settle_for(tree, warmed_new)
	done[0] = true


# True when that early count is enough: it ended after the opening view came up, and at least SETTLE_HOME_FRAMES of that
# view's own frames drew with no new pipeline (built: the count before the first of them) and none slow. False at the first
# one that was not, or when there is no count to go on: _warmup then waits for the whole quiet from there.
func _home_quiet(gen: int, early: Array, built: int) -> bool:
	if early.is_empty() or early[0]:
		return false
	var last := Time.get_ticks_msec()
	var shown := 0
	while not early[0] or shown < SETTLE_HOME_FRAMES:
		await get_tree().process_frame
		if _left(gen):
			return true   # no cover left to hold
		var now := Time.get_ticks_msec()
		if _cover_pipes() != built or now - last >= SETTLE_SLOW_MS:
			return false
		last = now
		shown += 1
	return true


const COVERED_WORK_MS := 15000
const COVERED_FRAME_MS := 100   # the most one frame counts: a cold shader compile holds a frame for seconds
var covered_work_ms := COVERED_WORK_MS   # a check shortens it


# Issue 4325: the hull debris and the opening threat map run on workers while the hulls and effects are warmed, so the load
# waits for them only here. Both end before the camera comes back. LOAD29 (7 chunks joined after the drain stopped
# watching: 83 pipelines and 7 s in one frame) still holds: world_living.gd warms new chunks off screen and joins them one
# a frame, and the last of them draws in the two pulled-back frames that follow, before the quiet the cover waits for.
# A threat map still running past the cover would hold a visible frame at the first read of the rules, and its worker owns
# them, so the battle cannot go on without it either. Work that never ends stops the load; the cover never drops over it.
func _covered_work(gen: int, threat: bool) -> void:
	if world != null and world.has_method("ship_debris_pending"):
		await _covered_wait(gen, "hull_debris", "hull debris", func() -> bool: return world.ship_debris_pending())
		if _left(gen): return
	if threat:
		await _covered_wait(gen, "opening_threat_wait", "opening threat map", func() -> bool: return _threat_tid >= 0)


# Each wait has its own limit. A window that cannot draw holds the debris warm-up, not a fault (issue 4274).
func _covered_wait(gen: int, phase: String, what: String, pending: Callable) -> void:
	if not pending.call():
		return
	load_phase = phase
	var waited := 0
	var last := Time.get_ticks_msec()
	while pending.call():
		if waited >= covered_work_ms:
			_load_worker_timeout(what)
			return
		await get_tree().process_frame
		if _left(gen): return
		var now := Time.get_ticks_msec()
		if not _window_held():
			waited += mini(now - last, COVERED_FRAME_MS)
		last = now


func _warmup(gen: int, arrivals: Array = [], prefetch_threat := false) -> void:
	stage_warm_skipped = false
	stage_warm_delta = {}
	stage_warmed_new = true
	pipe_base = -1
	pipe_base_surface_mesh = -1
	cover_drop_us = -1
	warming = true
	hud.loading(true)
	if prefetch_threat:
		_threat_request(true)
	load_phase = "world"
	if world != null: await world.wait_ready()
	if _left(gen): return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
	load_phase = "planet"
	await board.wait_planet()   # issue 1765: the board planet's maps load or bake behind the cover
	if _left(gen): return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
	load_phase = "pull_back"
	var keep := {"a": cam.a, "b": cam.b, "r": cam.r, "t": cam.t}
	cam.b = 0.6
	cam.r = maxf(cam.bounds.x, cam.bounds.y) * 2.4
	cam.t = Vector3.ZERO
	cam.snap()
	for i in 3:
		await get_tree().process_frame
		if _left(gen): return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
	# issue 1434 (LOAD22): with the whole board in view, the meshes held back since the load began get their first draw a
	# few new materials a frame (render/stage_in.gd); the effect warm-up below spreads its own
	# (hull debris still being cut joins later, warmed by its own stager: _covered_work waits for it before the cover drops)
	load_phase = "stage_in"
	await stage.drain(get_tree())
	if _left(gen): return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
	# issue 1434 (item 10): the title backdrop never fights, so it skips the death cuts, shield skins and effect warm-up
	var render_warmup := DisplayServer.get_name() != "headless"
	var prep := []
	var preparing := false
	var quiet := []
	if gfx != null and gfx.has_method("warmup") and not title_backdrop:
		# issue 1289: the reinforcement's hull is built, cut and drawn here with the others, then hidden until it arrives
		if render_warmup and not arrivals.is_empty():
			load_phase = "arrival_warm"
			arrival_warm = ArrivalWarm.new()
			arrival_warm.prepare(self, gfx, arrivals, Vector3.ZERO)
			var arrival_sil: Array[MeshInstance3D] = []
			for entry in arrival_warm.views:
				var asv: ShipView = entry.get("sv") as ShipView
				if is_instance_valid(asv):
					arrival_sil.append_array(asv.prepare_silhouette_warm_nodes())
			if not arrival_sil.is_empty():
				var ok_sil := await stage.warm_meshes(self, arrival_sil, "arrival silhouette",
					func() -> bool: return not _left(gen), true, Callable(), key_light, self)
				ShipView.release_silhouette_warm_nodes(arrival_sil)
				if not ok_sil or _left(gen):
					return
			for i in 2:
				await get_tree().process_frame
				if _left(gen): return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
		# issue 3990: on a warmed stage, only what this roster adds (any arrival hulls registered above included)
		var stage_plan: Dictionary = _stage_warm_plan() if render_warmup else {}
		stage_warm_skipped = not stage_plan.is_empty() and STAGE_WARM.nothing_new(stage_plan)
		stage_warm_delta = stage_plan if not stage_plan.is_empty() and not stage_warm_skipped else {}
		if _sliced():
			load_phase = "prepare_hulls"
			# Freeze intact hulls before drawing the effects. Shield workers can
			# finish during those draws, as they did during the old cut pass.
			preparing = true
			var prep_fx = gfx
			var begin_prep := func() -> void:
				prep.append(await prep_fx.prepare_battle_hulls(true))
			begin_prep.call()
			while prep.is_empty() and str(gfx.prep_step) != "shield skins":
				await get_tree().process_frame
				if _left(gen): return
			if not prep.is_empty() and not prep[0]:
				_load_worker_timeout("effects prep: " + gfx.prep_step)
				return
	if gfx != null and gfx.has_method("warmup") and render_warmup and not title_backdrop:
		if stage_warm_skipped:
			# issue 3055: the stage's effects drew every hull of this battle before; nothing new needs warming
			stage_warmed_new = false
			print("[load] battle stage: effect warm-up skipped (battle %d on the stage, every hull drawn before)" % stage_battles)
			if LoadClock.on:
				LoadClock.note("stage_warm_skipped", true)
			# Duet on PR 3079: the hull prep paused the late shader watch and only the warm-up starts it again, so a
			# skipped warm-up starts it here (after any remaining shield skins install)
			if gfx.get("prep_running") == true:
				gfx._late_watch_after_prep = true
			else:
				preload("res://fx/fx_hull.gd").start_late_watch()
		else:
			# issue 3990: a warmed stage draws only the roster's new hulls, factions and pilot cards (fx.gd warmup_delta); anything else
			# warms in full as before
			var delta := stage_warm_delta
			load_phase = "fx_warmup_delta" if not delta.is_empty() else "fx_warmup"
			# at most 20 s: a warm-up that never returns must never hold the battle (Opus review, Nov 3)
			var done := [false, -1]   # done, new items the delta drew (-1: the full warm-up)
			var run := func() -> void:
				if delta.is_empty():
					await gfx.warmup(cam)
				else:
					done[1] = await gfx.warmup_delta(cam, delta)
				done[0] = true
			run.call()
			var t0 := Time.get_ticks_msec()
			while not done[0] and Time.get_ticks_msec() - t0 < 20000:
				await get_tree().process_frame
				if _left(gen): return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
			# only a delta that finished and drew nothing new takes the short quiet below
			stage_warmed_new = delta.is_empty() or not done[0] or int(done[1]) != 0
			if not delta.is_empty():
				print("[load] battle stage: delta warm-up (battle %d on the stage): %s" % [stage_battles, str(gfx.stage_warm.last)])
				if LoadClock.on:
					LoadClock.note("stage_warm_delta", (gfx.stage_warm.last as Dictionary).duplicate())
		if arrival_warm != null:
			arrival_warm.park()
		# Issue 4312: start the settle wait now, under the wreck and camera frames below. A new pipeline or a slow frame in
		# any of them starts its count over, exactly as it would after them.
		quiet = [false]
		_settle_into(get_tree(), stage_warmed_new, quiet)
		load_phase = "wreck_hulk_warm"
		await board.warm_wreck_hulks(cam, func() -> bool: return not _left(gen))
		if _left(gen): return
	if preparing:
		if prep.is_empty():
			load_phase = "shield_skins"
			while prep.is_empty():
				await get_tree().process_frame
				if _left(gen): return
		_print_prep_clock()
		if not prep[0]:
			_load_worker_timeout("effects prep: " + gfx.prep_step)
			return
	await _covered_work(gen, prefetch_threat)
	if _left(gen): return
	# The firing-arc outline first drew at the round 2 handoff in KILLFT (issue 1843).
	# Use the camera's two held frames under the cover to draw its exact material and mesh format.
	# Issue 4217: on Max quality, also warm SSIL ON for at least one draw frame under the load cover
	# and restore it before dropping cover so hot-fracture SSIL ramp compiles zero pipelines mid-combat.
	if not title_backdrop:
		_warm_arc = _make_warm_fan_edge()
		add_child(_warm_arc)
		if render_warmup:
			_end_ssil_warm()
			_ssil_warm_saved = LOOK.warm_ssil_begin(env, str(args.get("quality", "max")))
			if not _ssil_warm_saved.is_empty():
				_ssil_warm_gen = gen
	load_phase = "camera_back"
	for i in 2:
		await get_tree().process_frame
		if _left(gen):
			if gen == _ssil_warm_gen:
				_end_ssil_warm()
			# A new build, stop_build(), or _exit_tree() already dropped this arc on a generation change.
			if gen == _build_gen:
				_drop_warm_arc()
			return
	if not _ssil_warm_saved.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if _left(gen):
			if gen == _ssil_warm_gen:
				_end_ssil_warm()
			if gen == _build_gen:
				_drop_warm_arc()
			return
	_end_ssil_warm()
	_drop_warm_arc()
	cam.a = keep["a"]
	cam.b = keep["b"]
	cam.r = keep["r"]
	cam.t = keep["t"]
	cam.snap()
	var built := _cover_pipes()
	await get_tree().process_frame
	if _left(gen): return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
	load_phase = "settle"
	# issue 3055: with nothing new warmed on the stage, the cover still waits for a quiet pipeline count, a few frames
	# instead of half a second (a compile still resets the count and holds the cover as before). Issue 3990: a delta
	# warm-up that drew anything new waits the full quiet (load_screen.gd settle_for).
	if not await _home_quiet(gen, quiet, built):
		await load("res://main/load_screen.gd").settle_for(get_tree(), stage_warmed_new)
	if _left(gen): return   # issues 1434 and 1519: a left battle stops here (parked in the tree, or out of it)
	load_phase = ""
	pipe_base = _pipe_count()
	pipe_base_surface_mesh = _pipe_surface_mesh_count()
	cover_drop_us = Time.get_ticks_usec()
	if stage_mode and not _world_key.is_empty():
		_stage_world_key = _world_key
	if LoadClock.on and not title_backdrop and not showcase:
		LoadClock.mark("cover_drop")
		LoadClock.note("ships", load_stats.duplicate())
		LoadClock.note("begin_us", begin_us.duplicate())
	hud.loading(false)
	warming = false
	# issue 3990 (Artoo on PR 3993): the cover is over, so a ship added from here (a reinforcement) is warm_arrival's; the
	# roster before it was the warm-up's, or known (a skipped warm-up), never both
	if gfx != null and gfx.has_method("cover_warm_done"):
		gfx.cover_warm_done()
	remove_from_group("battle_loading")
	cover_dropped.emit(pipe_base_surface_mesh, cover_drop_us)
	_live_cpu_end(cover_drop_us, "cover_drop")


func _enemy_fac_of(v: Dictionary) -> String:
	for u in v.get("units", []):
		if u["side"] == "enemy":
			return str(u["fac"])
	return "meridian"


func _enemy_fac() -> String:
	for u in V.get("units", []):
		if u["side"] == "enemy":
			return str(u["fac"])
	return "meridian"


const Plate := preload("res://ui/battle/ship_plate.gd")


static func plate_status(rules, unit) -> int:
	if unit == null or rules == null or rules.B == null: return 0
	var flags := Plate.FOLDED if rules.jt(unit.get("fold")) else 0
	var st: Dictionary = unit.get("st", {})
	if st.get("acid", 0) > 0:
		flags |= Plate.ACID
		if unit.hp <= 4: flags |= Plate.LETHAL
	if st.get("fire", 0) > 0:
		flags |= Plate.FIRE
		if unit.hp <= (st.fireDmg if rules.jt(st.get("fireDmg")) else 6): flags |= Plate.LETHAL
	var marks = rules.B.get("mark")
	if marks is Dictionary:
		var mark = marks.get("enemy" if unit.side == "player" else "player")
		if mark is Dictionary and mark.id == unit.id and mark.r == rules.B.round: flags |= Plate.MARKED
	return flags


func _index_view() -> void:
	VU.clear()
	_blast_shooter = {}
	_plate_state.clear()
	_plate_proj_cache.clear()
	_mark_inputs.clear()
	_mark_death_excl.clear()
	_mark_death_sig.clear()
	var can_read_rules: bool = api != null and _api_join() and api.has_method("unit")
	var rules_obj = _R() if can_read_rules else null
	var lock = V.get("locked_blast")
	var shooter = lock.get("shooter") if lock is Dictionary else null
	for u in V["units"]:
		VU[u["id"]] = u
		var friend: bool = u["side"] == "player"
		# Issue 4054 B2: one enemy ship, one name. The plate says the name the target card, the strip and the log say
		# (no "Destroyer 1" on the board beside a named card); the class stays on the card and the hover.
		var plate_name: String = u["name"]
		var parts := ShipSections.read(u)
		var ru = api.unit(str(u["id"])) if can_read_rules else null
		if u.id == shooter and ru != null:
			_blast_shooter = {"id": u.id, "side": u.side, "dmg": ru.dmg}
		var rc := HudModel.regen_cue(rules_obj, ru, u)
		_plate_state[u["id"]] = {"name": plate_name, "friend": friend, "sections": parts,
			"urgent": plate_status(rules_obj, ru), "sync": 0, "pd": 0,
			"hunter": not friend and bool(u.get("hunter", false)),
			"shield_max": float(u["shMax"]),
			"generator_lost": parts.size() == 3 and parts[1]["lost"] and u["shieldOff"],
			"hull_regen": int(rc["hull_regen"]),
			"reassembly": bool(rc["reassembly"])}


func _make_view(u: Dictionary) -> void:
	var sv = _make_view_node(u)
	if sv != null:
		_register_fx_ship(u, sv)


# the ship's node, hull and marker (no effects registration yet)
func _make_view_node(u: Dictionary) -> ShipView:
	if views.has(u["id"]):
		return null
	var sv = ShipView.new()
	sv.name = "ship_" + str(u["id"])
	add_child(sv)
	sv.setup(u, board.hex_world(u["q"], u["r"]), true)
	sv.set_marker(u["side"] == "player")
	views[u["id"]] = sv
	sv.calm = reduce_motion   # issue 1581: Reduce motion per view (no drift, bob or nod; half the ignition beat)
	disp[u["id"]] = _display_snapshot(u)
	_disp_gen += 1
	_sync_critical_hull(u["id"], u)
	return sv


# Issue 1434 (Astra item 2): a cold 24-ship load spent about 5 s building every ship in one main-thread call under the
# cover (worst ship 679 ms). Now the hull files load on worker threads from the moment the roster is known
# (_preload_hulls), and the cover draws between build steps. The look overrides, scene attachment and effects
# registration stay on the main thread. The log names the stage that costs most, so the next slice goes where the time is.
const LOAD_SLICE_MS := 8.0   # share a short slice across CPU steps, including the next ship
const LOAD_GEOMETRY_SLICE_US := 8000   # a single renderer readback can consume the rest of the frame budget
const LOAD_ROOM_SLICE_US := 8000       # room partition surface copy budget per frame slice (issue 2655 run 6)
const HULL_WORKER_LIMIT_MS := 15_000
var load_stats := {}   # issue 1434: the last sliced build's timings (bench/load_1434.gd)
var _preload := {}   # hull resource path -> the loaded resource (null while its threaded load runs)


func _preload_hulls(v: Dictionary) -> void:
	_drop_preload()
	var to_prefetch: Array[String] = []
	for u in v.get("units", []):
		var p := ShipView.hull_path(u)
		if p == "":
			p = ShipView.wing_res(u)   # issue 1434: a strike craft wing's model scene loads on a worker too
		if p == "" or _preload.has(p) or not ResourceLoader.exists(p):
			continue
		if _stage_models.has(p):
			var entry: Dictionary = _stage_models[p]
			_stage_models.erase(p)
			_stage_models[p] = entry   # most recently used models stay when a fresh roster rotates in
			_preload[p] = entry["source"]
			continue
		# The title shares already loaded models with the parked stage. Stream the other kits
		# individually in _make_views_sliced so a whole fleet of 4K atlases never lands at once.
		if title_backdrop and ShipView.is_kit_res(p) and not ResourceLoader.has_cached(p):
			continue
		if ResourceLoader.has_cached(p):
			var cached := ResourceLoader.get_cached_ref(p)
			if cached != null:
				_preload[p] = cached
				continue
		if not to_prefetch.has(p):
			to_prefetch.append(p)
	# Issue 4486: the headless dummy renderer has no lock on its RID tables, so hull meshes load on the main thread there.
	if DisplayServer.get_name() == "headless" and ShipView._prefetch_cap_override <= 0:
		for p in to_prefetch:
			var res := ResourceLoader.load(p)
			if res != null:
				_preload[p] = res
		return
	for p in stage.prefetch_ship_scenes(to_prefetch):
		_preload[p] = null


# The menu camera stays at radius 120 to 210. Keep each map's authored mip chain from
# 1024 down, including its original compression and normal channels. Never resample a map.
const TITLE_MAP_EDGE := 1024


static func _title_mips(image: Image) -> Image:
	if image == null or not image.has_mipmaps():
		return image
	var w := image.get_width()
	var h := image.get_height()
	var level := 0
	while maxi(w, h) > TITLE_MAP_EDGE and level < image.get_mipmap_count():
		level += 1
		w = maxi(1, w >> 1)
		h = maxi(1, h >> 1)
	if level == 0:
		return image
	return Image.create_from_data(w, h, level < image.get_mipmap_count(), image.get_format(),
		image.get_data().slice(image.get_mipmap_offset(level)))


# CACHE_MODE_IGNORE keeps diagnostic paths on private subresources. Only change private
# embedded materials, never a shared external material or one owned by the parked stage.
static func _title_materials(scene: PackedScene, path: String) -> Array:
	var unique := {}
	var state := scene.get_state()
	for i in state.get_node_count():
		for j in state.get_node_property_count(i):
			if state.get_node_property_name(i, j) != &"mesh":
				continue
			var mesh := state.get_node_property_value(i, j) as ArrayMesh
			if mesh == null:
				continue
			for si in mesh.get_surface_count():
				var mat := mesh.surface_get_material(si) as BaseMaterial3D
				if mat != null and mat.resource_path.begins_with(path + "::") and ResourceLoader.get_cached_ref(mat.resource_path) != mat:
					unique[mat] = true
	return unique.keys()


# Finish before any instance worker reads the scene. The same ORM map often occupies
# three slots. Keep one replacement by instance id so nothing here retains the 4K source.
func _load_title_kit(path: String, gen: int) -> bool:
	if ShipView.prefetch_cap() <= 0:
		return true   # setup_begin still has its normal load fallback
	var deadline := Time.get_ticks_msec() + HULL_WORKER_LIMIT_MS
	while ShipView.prefetch_in_flight_count() >= ShipView.prefetch_cap():
		if Time.get_ticks_msec() >= deadline:
			_load_worker_timeout("title hull " + path)
			return false
		if not await _ls_yield(gen, true):
			return false
	if ResourceLoader.load_threaded_request(path, "PackedScene", false, ResourceLoader.CACHE_MODE_IGNORE) != OK:
		return true   # setup_begin still has its normal load fallback
	ShipView.track_external_load(path)
	_preload[path] = null
	while ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		if Time.get_ticks_msec() >= deadline:
			_load_worker_timeout("title hull " + path)
			return false
		if not await _ls_yield(gen, true):
			return false
	var scene := ResourceLoader.load_threaded_get(path) as PackedScene
	ShipView.untrack_external_load(path)
	if scene == null:
		_preload.erase(path)
		return true
	_preload[path] = scene
	if ResourceLoader.get_cached_ref(path) == scene:
		return true
	var replacements := {}
	for mat: BaseMaterial3D in _title_materials(scene, path):
		for slot in BaseMaterial3D.TEXTURE_MAX:
			var tex := mat.get_texture(slot) as ImageTexture
			if tex == null or maxi(tex.get_width(), tex.get_height()) <= TITLE_MAP_EDGE:
				continue
			var id := tex.get_instance_id()
			if not replacements.has(id):
				var maps := _title_mips(tex.get_image())
				if maps == null or maps.get_size() == Vector2i(tex.get_size()):
					continue
				replacements[id] = ImageTexture.create_from_image(maps)
				if not await _ls_yield(gen, true):
					return false
			mat.set_texture(slot, replacements[id])
	return true


# issue 1434 (LOAD30d warm title: a 1131 ms draw in the backdrop's start with one pipeline and no viewport time, just
# after the hull reads were asked for): how many of this load's hull reads have finished, so the load bench can put a
# long draw against the reads (and the textures they upload) that landed before it
func hull_reads_done() -> int:
	var n := 0
	for p in _preload:
		if _preload[p] != null or ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_LOADED:
			n += 1
	return n


# Collect finished work once, including on a successful load. Hand anything still running to the frame reaper.
func _drop_preload() -> void:
	var loads: Array = []
	var prefetched: Array = []
	for p in _preload:
		if _preload[p] == null:
			if ShipView.has_prefetched_scene(p):
				prefetched.append(p)
			elif ShipView.has_retired_load(p):
				continue
			else:
				var st := ResourceLoader.load_threaded_get_status(p)
				if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
					loads.append(p)
				elif st != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
					ResourceLoader.load_threaded_get(p)
	_preload.clear()
	if not prefetched.is_empty():
		ShipView.retire_prefetched_scenes(prefetched)
		stage.forget_prefetched_scenes(prefetched)
	var insts: Array = []
	for k in _inst_tasks:
		var e: Dictionary = _inst_tasks[k]
		if WorkerThreadPool.is_task_completed(int(e["tid"])):
			WorkerThreadPool.wait_for_task_completion(int(e["tid"]))
			var n = e["out"][0]
			if n != null and is_instance_valid(n) and (n as Node).get_parent() == null:
				(n as Node).free()
		else:
			insts.append(e)
	_inst_tasks.clear()
	if not loads.is_empty() or not insts.is_empty():
		ShipView.retire_build(loads, insts)


func _load_worker_timeout(stage_name: String) -> void:
	stop_build()
	_drop_preload()
	if gfx != null and gfx.has_method("release"):
		gfx.set_process(false)
		gfx.release(false)
	var reason := "Battle worker timed out during " + stage_name + "."
	if bot or showcase:
		_stop_before_battle(reason)
	else:
		_show_recovery("The battle load stopped responding. You can return to the title.", reason)


# Issue 1434, PC run 1 (OPUS1434_LOAD2): one ship's build still took up to 566 ms (V16_37 setup, about 520 ms in every
# battle) and one effects registration up to 518 ms. So a kit hull is now instantiated on a worker thread (a node that is
# not in the tree yet; it joins the tree on the main thread in setup_begin), a few ships ahead of the build; setup is
# split in two (setup_begin: the hull node; setup_end: look, fit, engines, ring) with a frame between them when the
# stretch is long; and the worst ship's stages and effects parts are logged.
const INST_AHEAD := 3
var _inst_tasks := {}   # unit index -> {"tid", "out": [instance]}
var _room_tid := -1     # at most one room-LOD decode worker in the sliced setup loop
var _paint_tid := -1    # at most one cold shader/layout in the sliced paint loop
var _hull_analyses: Array[Dictionary] = []   # bounded concurrent hull geometry jobs, registered in roster order
var _ls := {}           # the sliced build's stats in progress
var _ls_t := 0          # start of the current main-thread stretch
var _ls_step := ""
var _ls_step_at := 0
var _ls_steps := {}
var load_ship_code := ""   # ship active in the load bench's frame trace
var load_ship_install := 0 # serial bumped when each staged ship attaches after warm-up


func _retire_room_task() -> void:
	if _room_tid < 0:
		return
	var tid := _room_tid
	_room_tid = -1
	ShipView.retire_build([], [{"tid": tid, "out": []}])


func _retire_paint_prime() -> void:
	if _paint_tid >= 0:
		var tid := _paint_tid
		_paint_tid = -1
		if WorkerThreadPool.is_task_completed(tid):
			WorkerThreadPool.wait_for_task_completion(tid)
		else:
			ShipView.retire_build([], [{"tid": tid, "out": []}])
	stage.cancel_paint_primes()


const FX_HULL := preload("res://fx/fx_hull.gd")


static func _max_hull_analyses() -> int:
	if not FX_HULL.cold_load4() or not FX_HULL.analysis_primed:
		return 1
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if threads <= 0:
		threads = OS.get_processor_count()
	return clampi(threads / 2, 2, 4)


func _debris_array_reader() -> Callable:
	if not FX_HULL.cold_load4() or gfx == null or not ("hull_arrays" in gfx):
		return Callable()
	var fx_ref = gfx
	var ship_script := load("res://fx/fx_ship.gd")
	return func(ship: Node3D, mesh: Mesh, si: int) -> Array:
		return ship_script.read_surface_arrays(fx_ref, ship, mesh, si, true)


func _retire_hull_analysis() -> void:
	if _hull_analyses.is_empty():
		return
	var retired: Array[int] = []
	for entry: Dictionary in _hull_analyses:
		var analysis: Dictionary = entry.get("analysis", {})
		var work: Dictionary = analysis.get("geometry", {})
		# Both full geometry and a cached hull with a new sample seed use this task slot.
		var tid := int(work.get("tid", -1))
		if tid >= 0:
			var cancel = work.get("cancel")
			if cancel != null:
				cancel.stop()
			retired.append(tid)
	_hull_analyses.clear()
	if not retired.is_empty():
		# Drain parents and late part helpers together, even if a parent exits during the quit drain.
		load("res://fx/fx.gd")._retire(retired, [])


func _start_inst(units: Array, from: int) -> void:
	stage.pump_prefetched_scenes()
	for j in range(from, mini(from + INST_AHEAD, units.size())):
		if _inst_tasks.has(j):
			continue
		var p := ShipView.hull_path(units[j])
		if not _preload.has(p) or not ShipView.is_kit_res(p):
			continue
		if _preload[p] == null:
			if ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_LOADED:
				continue
			_preload[p] = ShipView.collect_prefetched(p)
		var ps = _preload[p]
		if not (ps is PackedScene):
			continue
		var out := [null]
		var tid := WorkerThreadPool.add_task(func() -> void: out[0] = (ps as PackedScene).instantiate())
		_inst_tasks[j] = {"tid": tid, "out": out}


func _ls_mark(next: String, now: int) -> void:
	if not _ls_step.is_empty():
		_ls_steps[_ls_step] = int(_ls_steps.get(_ls_step, 0)) + now - _ls_step_at
	_ls_step = next
	_ls_step_at = now


func _ls_record(now: int) -> void:
	_ls_mark(_ls_step, now)
	var elapsed := now - _ls_t
	if elapsed > int(_ls["worst_stretch"]):
		_ls["worst_stretch"] = elapsed
		_ls["worst_stretch_ship"] = load_ship_code
		_ls["worst_stretch_steps"] = _ls_steps.duplicate()


# a frame for the cover when the current stretch has run past LOAD_SLICE_MS; false when the build was stopped
func _ls_yield(gen: int, force := false) -> bool:
	var now := Time.get_ticks_usec()
	if not force and now - _ls_t <= LOAD_SLICE_MS * 1000.0:
		return true
	_ls_record(now)
	await get_tree().process_frame
	if gen != _build_gen:
		return false
	_ls["frames"] += 1
	_ls_t = Time.get_ticks_usec()
	var waits: Dictionary = _ls.get_or_add("frame_wait_us", {})
	waits[_ls_step] = int(waits.get(_ls_step, 0)) + _ls_t - now
	var turns: Dictionary = _ls.get_or_add("frame_wait_n", {})
	turns[_ls_step] = int(turns.get(_ls_step, 0)) + 1
	_ls_step_at = _ls_t
	_ls_steps.clear()
	return true


func _prime_ship_paint(gen: int, work: Dictionary) -> bool:
	SKEEP.event("ship %s prime paint (%s fmt %x)" % [load_ship_code,
		StageIn._warm_shader_name(work["mat"]), int(work["surface"]["format"])])
	var deadline := Time.get_ticks_msec() + HULL_WORKER_LIMIT_MS
	var parallel := StageIn.parallel_paint_prime_enabled(stage)
	var cap := StageIn.paint_prime_concurrency()
	var task_fn: Callable = stage.paint_prime_callable(work) if stage != null else StageIn.bake_paint_prime.bind(work)
	_paint_tid = WorkerThreadPool.add_task(task_fn, true, "ship paint prime")
	if parallel:
		# Issue 4108: dispatch bounded sibling paint-prime workers from the main thread only (never nested inside a worker).
		stage.pump_paint_primes(maxi(cap - 1, 1))
	# Yield at least once even for a cache hit. No proxy draw shares this frame; in serial mode only one
	# cold paint-prime runs per frame, while parallel mode runs bounded sibling workers (up to cap) while
	# setup_look still gates unseen override binds one per frame.
	while true:
		if not await _ls_yield(gen, true):
			return false
		if _paint_tid >= 0 and WorkerThreadPool.is_task_completed(_paint_tid):
			var err := WorkerThreadPool.wait_for_task_completion(_paint_tid)
			_paint_tid = -1
			if err == OK:
				stage.finish_paint_prime(work["key"])
			else:
				_retire_paint_prime()
				return false
		var pending := stage.pump_paint_primes(maxi(cap - (1 if _paint_tid >= 0 else 0), 1)) if parallel else 0
		if _paint_tid < 0 and pending == 0:
			return true
		if Time.get_ticks_msec() >= deadline:
			_load_worker_timeout("ship paint " + load_ship_code)
			return false
	return false


func _setup_ship_paint(sv: ShipView, gen: int, look_shader_sigs: Dictionary, prime: bool) -> bool:
	var known: bool = sv.stage_paint != null and bool(sv.stage_paint["warm"])
	# Keep stage as the Callable receiver (via bind) so ShipView can still inspect the stager for parallel priming,
	# while draining any sibling shader sigs reaped inside paint_surface_ready directly into look_shader_sigs.
	var paint_ready := stage.paint_surface_ready.bind(null if known else look_shader_sigs) if prime else Callable()
	while true:
		_ls_mark("paint surfaces", Time.get_ticks_usec())
		if prime and not known:
			for sig in stage.take_completed_paint_sigs():
				look_shader_sigs[sig] = true
		# The stager still primes any new material/layout. A remembered model need not stop just for a shader's first visit this load.
		var looked := sv.setup_look(int(LOAD_SLICE_MS * 1000.0), null if known else look_shader_sigs, paint_ready)
		# Flush new material shaders before the worker asks the renderer for their pipelines.
		if not await _ls_yield(gen, not looked):
			return false
		var work := stage.take_paint_prime()
		if not work.is_empty():
			_ls_mark("prime ship paint", Time.get_ticks_usec())
			if not await _prime_ship_paint(gen, work):
				return false
			# This layout and any worker-primed sibling layouts have already crossed both
			# the shader flush and the worker fence. Binding them need not burn extra frames.
			look_shader_sigs[StageIn._warm_material_key(work.mat)] = true
			for sig in stage.take_completed_paint_sigs():
				look_shader_sigs[sig] = true
		if looked:
			return true
	return false


func _install_ship(gen: int, install: Dictionary, total: int) -> bool:
	var u: Dictionary = install.unit
	var sv: ShipView = install.view
	var pm_was: Node.ProcessMode = install.mode
	# Every later ship waits on the front one, so its analysis starts here even with the other workers busy.
	if install.has("twin") and not await _start_hull_analysis(gen, install):
		return false
	var analysis: Dictionary = install.get("analysis", {})
	load_ship_code = sv.code
	if not analysis.is_empty():
		var tid := int(analysis.geometry.tid)
		var wait_at := Time.get_ticks_usec()
		_ls_mark("hull worker poll", wait_at)
		while tid >= 0 and not WorkerThreadPool.is_task_completed(tid):
			if Time.get_ticks_msec() >= install.deadline:
				_load_worker_timeout("hull analysis " + sv.code)
				return false
			if not await _ls_yield(gen, true):
				return false
		_ls["wait"] += Time.get_ticks_usec() - wait_at
	if not await _ls_yield(gen):
		return false
	if not _hull_analyses.is_empty() and is_same(_hull_analyses[0], install):
		_hull_analyses.pop_front()
	var prof0: Dictionary = (gfx.prof as Dictionary).duplicate() if gfx != null and "prof" in gfx else {}
	var tr := Time.get_ticks_usec()
	_ls_mark("register effects", tr)
	_register_fx_ship(u, sv, analysis, bool(install.get("rest_ready", false)))
	sv.process_mode = pm_was
	var fx_us := Time.get_ticks_usec() - tr
	_ls["fx"] += fx_us
	if fx_us > _ls["worst_fx"]:
		_ls["worst_fx"] = fx_us
		_ls["worst_fx_code"] = sv.code
		var parts := {}
		if gfx != null and "prof" in gfx:
			for k in gfx.prof:
				if str(k).begins_with("add:"):
					var d := int(gfx.prof[k]) - int(prof0.get(k, 0))
					if d > 0:
						parts[k] = d
		_ls["worst_fx_parts"] = parts
	hud.loading_count(install.count, total)
	if not await _start_twins(gen):
		return false
	# Issue 4312: small ships share a frame. A registration that filled the slice still ends it.
	return await _ls_yield(gen)


func _drain_ready_hull_analyses(gen: int, total: int) -> bool:
	while not _hull_analyses.is_empty():
		var front: Dictionary = _hull_analyses[0]
		if front.has("twin"):
			if not await _start_twins(gen):
				return false
			if front.has("twin"):
				break   # no worker is free for it yet
		var analysis: Dictionary = front.get("analysis", {})
		var tid := int(analysis.get("geometry", {}).get("tid", -1))
		if tid >= 0 and not WorkerThreadPool.is_task_completed(tid):
			break
		if not await _install_ship(gen, front, total):
			return false
	return true


# Issue 4312: a finished analysis waits its turn to register (roster order) but holds no worker. Only running ones count
# against the cap, so one slow hull at the front no longer idles the others.
func _running_hull_analyses() -> int:
	var n := 0
	for entry: Dictionary in _hull_analyses:
		var tid := int(entry.get("analysis", {}).get("geometry", {}).get("tid", -1))
		if tid >= 0 and not WorkerThreadPool.is_task_completed(tid):
			n += 1
	return n


# Slice this ship's renderer readbacks, then leave its geometry and sampling to a worker. The hull holds its fitted pose
# until it registers, so a twin (another ship on a hull still being built) can start as late as the first one's result.
func _start_hull_analysis(gen: int, install: Dictionary) -> bool:
	install.erase("twin")
	var u: Dictionary = install.unit
	var sv: ShipView = install.view
	var was_code := load_ship_code
	load_ship_code = sv.code
	var geo_time := [Time.get_ticks_usec(), 0]
	_ls_mark("hull geometry snapshot", geo_time[0])
	var ms_list: Array = sv.meshes if not sv.a4 else []
	var squad := bool(u["squadron"]) or str(u["cls"]) == "Squadron"
	var checkpoint := func() -> bool:
		geo_time[1] += Time.get_ticks_usec() - int(geo_time[0])
		var keep := true
		if Time.get_ticks_usec() - _ls_t >= LOAD_GEOMETRY_SLICE_US:
			keep = await _ls_yield(gen, true)
		geo_time[0] = Time.get_ticks_usec()
		return keep
	var analysis: Dictionary = await load("res://fx/fx_ship.gd").begin_hull_analysis(gfx, sv, str(u["id"]), squad, ms_list, checkpoint)
	if analysis.is_empty():
		return false
	install.analysis = analysis
	install.deadline = Time.get_ticks_msec() + HULL_WORKER_LIMIT_MS
	var geometry: Dictionary = analysis["geometry"]
	# Issue 3722: FxHull._join_geometry caches faces and the collision tree
	# only for a keyed build. Reuse existing stage hits, but keep new title
	# geometry local to this ship's registration.
	if title_backdrop:
		geometry.erase("key")
	if geometry.has("key") and int(geometry["tid"]) >= 0:
		install.building_tag = install.hull_tag
	var g_us := int(geo_time[1]) + Time.get_ticks_usec() - int(geo_time[0])
	_ls["geo"] = int(_ls.get("geo", 0)) + g_us
	if g_us > int(_ls.get("worst_geo", 0)):
		_ls["worst_geo"] = g_us
		_ls["worst_geo_code"] = sv.code
	load_ship_code = was_code
	return true


# An earlier ship is still building this hull's geometry. Its twin waits for that result in FxHull's shared cache.
func _hull_in_build(hull_tag: String) -> bool:
	if hull_tag.is_empty():
		return false
	for entry: Dictionary in _hull_analyses:
		if str(entry.get("building_tag", "")) == hull_tag:
			return true
	return false


# Start the twins whose hull has just registered, oldest first. They only sample a finished tree, so a couple may run
# beside the full builds instead of waiting for one to end.
const TWIN_WORKERS := 2


func _start_twins(gen: int) -> bool:
	for entry: Dictionary in _hull_analyses.duplicate():
		if not entry.has("twin") or _hull_in_build(entry.hull_tag):
			continue
		if _running_hull_analyses() >= _max_hull_analyses() + TWIN_WORKERS:
			break
		if not await _start_hull_analysis(gen, entry):
			return false
	return true


# Wait until one more analysis may start. Ships ready at the front register meanwhile and their twins go first; with
# neither, the cover draws.
func _free_hull_worker(gen: int, total: int) -> bool:
	while _running_hull_analyses() >= _max_hull_analyses():
		if not await _drain_ready_hull_analyses(gen, total) or not await _start_twins(gen):
			return false
		if _running_hull_analyses() < _max_hull_analyses():
			break
		var front: Dictionary = _hull_analyses[0]
		load_ship_code = (front.view as ShipView).code
		if Time.get_ticks_msec() >= int(front.deadline):
			_load_worker_timeout("hull analysis " + load_ship_code)
			return false
		var wait_at := Time.get_ticks_usec()
		_ls_mark("hull worker poll", wait_at)
		if not await _ls_yield(gen, true):
			return false
		_ls["wait"] += Time.get_ticks_usec() - wait_at
	return true


func _make_views_sliced(gen: int) -> bool:
	var units: Array = V["units"]
	var total := units.size()
	var t0 := Time.get_ticks_usec()
	_ls_t = t0
	_ls_step_at = t0
	_ls_step = "schedule hull"
	_ls_steps.clear()
	load_ship_install = 0
	_ls = {"worst_stretch": 0, "frames": 0, "wait": 0, "setup": 0, "fx": 0, "worst_setup": 0, "worst_fx": 0, "worst_code": "",
		"ship_warm_us": 0, "ship_warm_frames": 0, "room_worst_steps": {},
		"worst_stages": {}, "worst_fx_code": "", "worst_fx_parts": {}, "worker_insts": 0}
	var ok := true
	var fast := FX_HULL.cold_load4() and not title_backdrop
	var debris_reader := _debris_array_reader()
	var look_shader_sigs := {}
	hud.loading_count(0, total)
	for i in total:
		var u: Dictionary = units[i]
		if views.has(u["id"]):
			continue
		if fast and not await _drain_ready_hull_analyses(gen, total):
			return false
		_ls_mark("schedule hull", Time.get_ticks_usec())
		var p := ShipView.hull_path(u)
		if title_backdrop and not p.is_empty() and not _preload.has(p) and ShipView.is_kit_res(p) and ResourceLoader.exists(p):
			if not await _load_title_kit(p, gen):
				return false
		_start_inst(units, i)
		if p == "":
			p = ShipView.wing_res(u)   # issue 1434: wait for a wing's model on the worker, never load it here
		if _preload.has(p) and _preload[p] == null:
			ShipView.promote_prefetched_scene(p)
		load_ship_code = p.get_file().get_basename()
		var tw := Time.get_ticks_usec()
		_ls_mark("hull handoff", tw)
		var deadline := Time.get_ticks_msec() + HULL_WORKER_LIMIT_MS
		# the hull file, then its worker instance (the cover keeps drawing while either is still running)
		while (_preload.has(p) and _preload[p] == null and ShipView.is_prefetch_pending(p)) \
				or (_inst_tasks.has(i) and not WorkerThreadPool.is_task_completed(int(_inst_tasks[i]["tid"]))):
			if Time.get_ticks_msec() >= deadline:
				_load_worker_timeout("hull load " + p)
				return false
			ok = await _ls_yield(gen, true)
			if not ok:
				return false
			if _preload.has(p) and _preload[p] == null:
				ShipView.promote_prefetched_scene(p)
			_start_inst(units, i)
		if _preload.has(p) and _preload[p] == null:
			_preload[p] = ShipView.collect_prefetched(p)   # held until the views are built, so setup's load() is a cache hit
		var inst: Node3D = null
		if _inst_tasks.has(i):
			WorkerThreadPool.wait_for_task_completion(int(_inst_tasks[i]["tid"]))
			inst = _inst_tasks[i]["out"][0]
			_inst_tasks.erase(i)
			if inst != null:
				_ls["worker_insts"] += 1
		_ls["wait"] += Time.get_ticks_usec() - tw
		var ts := Time.get_ticks_usec()
		_ls_mark("setup begin", ts)
		var sv = ShipView.new()
		sv.name = "ship_" + str(u["id"])
		var staged := title_backdrop or ShipView.is_kit_res(p)
		var paint = _stage_model_paint(p) if staged and stage_mode else null
		var warm_model: bool = paint != null and bool(paint["warm"])
		if warm_model:
			_ls["warm_models"] = int(_ls.get("warm_models", 0)) + 1
		if staged:
			_staged_ship = sv   # stop_build and _exit_tree own this off-tree node if the build is left
		else:
			add_child(sv)
		sv.pre_inst = inst
		sv.stage_paint = paint
		sv.setup_begin(u, board.hex_world(u["q"], u["r"]), true, true)
		load_ship_code = sv.code
		var used := Time.get_ticks_usec() - ts
		ok = await _ls_yield(gen)
		if not ok:
			return false
		var room_time := [Time.get_ticks_usec(), 0]
		var room_code: String = sv.code
		var room_worst_steps: Dictionary = _ls["room_worst_steps"]
		var record_room_step := func(step: String) -> void:
			var elapsed := Time.get_ticks_usec() - int(room_time[0])
			room_time[1] += elapsed
			if not room_worst_steps.has(room_code) or elapsed > int(room_worst_steps[room_code][1]):
				room_worst_steps[room_code] = [step, elapsed]
		_ls_mark("split rooms", room_time[0])
		var room_deadline := Time.get_ticks_msec() + HULL_WORKER_LIMIT_MS
		var room_checkpoint := func(force_yield: bool, step: String) -> bool:
			if gen != _build_gen:
				return false
			record_room_step.call(step)
			var keep := true
			if force_yield:
				if Time.get_ticks_msec() >= room_deadline:
					_load_worker_timeout("room partition " + room_code)
					return false
				keep = await _ls_yield(gen, true)
			elif Time.get_ticks_usec() - _ls_t >= LOAD_ROOM_SLICE_US:
				keep = await _ls_yield(gen, true)
			room_time[0] = Time.get_ticks_usec()
			return keep
		var room_worker := func(tid: int) -> void:
			_room_tid = tid
		ok = await ShipView.setup_rooms(sv, room_checkpoint, room_worker)
		if not ok:
			_retire_room_task()
			return false
		_room_tid = -1
		record_room_step.call("apply room partition and collect hull meshes")
		var room_us := int(room_time[1])
		used += room_us
		if room_us > 0:
			sv.stage_us["rooms"] = room_us
		ok = await _ls_yield(gen)
		if not ok:
			return false
		# Match the covered warm queue to the painted layout before any cold override binds.
		var prime := staged and not title_backdrop and StageIn.ship_warm_enabled()
		if not await _setup_ship_paint(sv, gen, look_shader_sigs, prime):
			return false
		used += int(sv.stage_us.get("look", 0))
		# Keep the original one-ship overlap until the first complete geometry and sample run has joined.
		if not fast or _max_hull_analyses() == 1:
			while not _hull_analyses.is_empty():
				if not await _install_ship(gen, _hull_analyses[0], total):
					return false
		elif not await _drain_ready_hull_analyses(gen, total):
			return false
		load_ship_code = sv.code
		var te := Time.get_ticks_usec()
		_ls_mark("fit and finish", te)
		sv.setup_end()
		sv.stage_paint = null
		sv.set_marker(u["side"] == "player")
		used += Time.get_ticks_usec() - te
		if staged:
			ok = await _ls_yield(gen)
			if not ok:
				return false
			# Warm the real drop-line and dot shaders once on the first combat ship regardless of
			# preferred height, so a capital lifted by clearance in _set_rest_band never compiles
			# them after attach. Unlifted capitals drop the temporary nodes before entering the tree.
			var wants_drop: bool = not title_backdrop and gfx != null and "starboard_z" in gfx and gfx.has_method("add_ship")
			var keep_drop: bool = wants_drop and absf(ALT_BAND.height(u)) >= ShipView.DROP_MIN
			var temp_drop: bool = wants_drop and not warm_model and not keep_drop and not look_shader_sigs.has(&"fx_drop")
			if keep_drop or temp_drop:
				sv.prepare_drop()
				if sv.drop != null and not look_shader_sigs.has(&"fx_drop"):
					look_shader_sigs[&"fx_drop"] = true
					ok = await _ls_yield(gen, true)
					if not ok:
						return false
			# Issue 2655 run 6: warm SH.RCS_JET before the first combat ship attaches so idle
			# station-keeping puffs during pull_back or hull_debris never compile a surface pipeline.
			var temp_rcs: MeshInstance3D = null
			if wants_drop and not warm_model and not look_shader_sigs.has(&"fx_rcs_jet"):
				temp_rcs = ShipView.build_rcs_jet("sunward", Vector3.RIGHT, 1.0, 0.2, 0.5, 0.01, 0.5)
				temp_rcs.name = "fx_rcs_warm"
				look_shader_sigs[&"fx_rcs_jet"] = true
				ok = await _ls_yield(gen, true)
				if not ok:
					temp_rcs.free()
					return false
			# Use the existing title/battle pipeline warm-up before attaching the
			# painted kit. Combat also needs its lit and shadow variants.
			var label: String = ("title ship " if title_backdrop else "battle ship ") + sv.code
			load_phase = "ship_warm"
			var warm_at := Time.get_ticks_usec()
			_ls_mark("prepare warm draw", warm_at)
			var warm_frames := int(_ls["frames"])
			var warm_nodes: Array = sv.meshes.duplicate()
			if sv.ring != null:
				warm_nodes.append(sv.ring)
			if sv.marker != null:
				warm_nodes.append(sv.marker)
			if sv.drop != null:
				warm_nodes.append(sv.drop)
			if sv.drop_dot != null:
				warm_nodes.append(sv.drop_dot)
			if temp_rcs != null:
				warm_nodes.append(temp_rcs)
			var temp_sil: Array[MeshInstance3D] = []
			if not title_backdrop:
				temp_sil = sv.prepare_silhouette_warm_nodes()
				warm_nodes.append_array(temp_sil)
			ok = await stage.warm_meshes(self, warm_nodes, label, func() -> bool: return gen == _build_gen,
				not title_backdrop, _ls_yield.bind(gen, true), key_light, sv)
			ShipView.release_silhouette_warm_nodes(temp_sil)
			temp_sil.clear()
			if temp_rcs != null:
				temp_rcs.free()
				temp_rcs = null
			if not ok or gen != _build_gen or not is_inside_tree():
				return false
			if temp_drop:
				sv.release_drop()
			load_phase = "ships"
			_ls["ship_warm_frames"] += int(_ls["frames"]) - warm_frames
			_ls["ship_warm_us"] += Time.get_ticks_usec() - warm_at
			_ls_mark("attach live ship", Time.get_ticks_usec())
			load_ship_install += 1
			_staged_ship = null
			add_child(sv)
		elif not title_backdrop:
			var temp_sil := sv.prepare_silhouette_warm_nodes()
			if not temp_sil.is_empty():
				ok = await stage.warm_meshes(self, temp_sil, "battle ship silhouette " + sv.code,
					func() -> bool: return gen == _build_gen, true, _ls_yield.bind(gen, true), key_light, sv)
				ShipView.release_silhouette_warm_nodes(temp_sil)
				if not ok or gen != _build_gen or not is_inside_tree():
					return false
		views[u["id"]] = sv
		disp[u["id"]] = _display_snapshot(u)
		_disp_gen += 1
		_sync_critical_hull(u["id"], u)
		_ls["setup"] += used
		if used > _ls["worst_setup"]:
			_ls["worst_setup"] = used
			_ls["worst_code"] = sv.code
			_ls["worst_stages"] = sv.stage_us.duplicate()
		# Hold the fitted pose until registration. Slice the renderer readbacks,
		# then leave the geometry and sampling to the worker.
		var pm_was: Node.ProcessMode = sv.process_mode
		sv.process_mode = Node.PROCESS_MODE_DISABLED
		ok = await _ls_yield(gen)
		if not ok:
			return false
		var install := {"unit": u, "view": sv, "mode": pm_was, "count": i + 1,
			"deadline": Time.get_ticks_msec() + HULL_WORKER_LIMIT_MS,
			"analysis": {}, "rest_ready": false, "building_tag": "", "hull_tag": ""}
		if gfx != null and "starboard_z" in gfx and gfx.has_method("add_ship"):
			# The altitude band moves the hull in its root frame. Set it before keying the BVH,
			# just as for effect registration, or registration rebuilds the geometry at the new pose.
			_ls_mark("altitude band", Time.get_ticks_usec())
			var had_drop: bool = sv.drop != null
			_set_rest_band(u, sv)
			if not had_drop and sv.drop != null:
				ok = await _ls_yield(gen, true)
				if not ok:
					return false
			# Issue 4051: start this faction's board-debris cut as soon as its first source hull and altitude band
			# are settled, overlapping with hull geometry analysis and subsequent ships.
			if fast and world != null and world.has_method("queue_ship_debris_faction_sliced"):
				var early_debris_check := func() -> bool:
					return await _ls_yield(gen, true)
				await world.queue_ship_debris_faction_sliced(sv, early_debris_check, debris_reader)
				if gen != _build_gen or not is_inside_tree():
					return false
			# If an earlier in-flight job is building the same hull geometry key, start after it registers, so this ship
			# hits FxHull's shared BVH cache instead of building the same BVH twice. The ships behind it go on meanwhile.
			install.hull_tag = "%s|%s" % [sv.code, sv.hull_res] if not sv.hull_res.is_empty() else ""
			if _hull_in_build(install.hull_tag):
				install.twin = true
			else:
				if not await _free_hull_worker(gen, total) or not await _start_hull_analysis(gen, install):
					return false
			# Keep registration's second clearance solve in roster order, before a new neighbour enters views.
			if fast:
				_set_rest_band(u, sv)
				install.rest_ready = true
			load_ship_code = sv.code
		var waits: bool = install.has("twin") or (not install.analysis.is_empty() and int(install.analysis.geometry.tid) >= 0)
		if waits or not _hull_analyses.is_empty():
			_hull_analyses.append(install)
			if fast and not await _drain_ready_hull_analyses(gen, total):
				return false
		elif not await _install_ship(gen, install, total):
			return false
	while not _hull_analyses.is_empty():
		if not await _install_ship(gen, _hull_analyses[0], total):
			return false
	_ls_record(Time.get_ticks_usec())
	_ls["ships"] = total
	_ls["ms"] = (Time.get_ticks_usec() - t0) / 1000
	load_ship_code = ""
	load_stats = _ls   # read by bench/load_1434.gd (times in microseconds, ms in milliseconds)
	if stage_mode:
		for p in _preload:
			if _stage_models.has(p):
				_stage_models[p]["warm"] = true
	_drop_preload()
	hud.loading_count(0, 0)
	print("[load] %d ships built in %d ms over %d frames%s: longest stretch %d ms; ship setup %d ms (worst %d ms, %s: %s), effects registration %d ms (worst %d ms, %s: %s), hull geometry snapshot %d ms (worst %d ms, %s), waiting on hull files and workers %d ms; %d hulls instanced on workers" % [
		total, _ls["ms"], _ls["frames"], " (title backdrop)" if title_backdrop else "", _ls["worst_stretch"] / 1000,
		_ls["setup"] / 1000, _ls["worst_setup"] / 1000, _ls["worst_code"], _us_ms(_ls["worst_stages"]),
		_ls["fx"] / 1000, _ls["worst_fx"] / 1000, _ls["worst_fx_code"], _us_ms(_ls["worst_fx_parts"]),
		int(_ls.get("geo", 0)) / 1000, int(_ls.get("worst_geo", 0)) / 1000, str(_ls.get("worst_geo_code", "-")), _ls["wait"] / 1000, _ls["worker_insts"]])
	print("[load] ship frame waits (ms) ", _us_ms(_ls.get("frame_wait_us", {})))
	if int(_ls["ship_warm_frames"]) > 0:
		print("[load] ship pipeline warm-up: %.1f ms wall time over %d frames (CPU stretches counted above)" %
			[float(_ls["ship_warm_us"]) / 1000.0, _ls["ship_warm_frames"]])
	return true


# {"inst": 412345, ...} in microseconds -> "inst 412, ..." in milliseconds (the load log)
static func _us_ms(d: Dictionary) -> String:
	var parts := PackedStringArray()
	for k in d:
		parts.append("%s %d" % [str(k).trim_prefix("add:"), int(d[k]) / 1000])
	return ", ".join(parts) if not parts.is_empty() else "-"


func _register_fx_ship(u: Dictionary, sv: ShipView, analysis := {}, rest_ready := false) -> void:
	# issue 1582: the class altitude band and drop-line, set here so every way a view is built (the opening roster,
	# reinforcements, a revived or captured hull) gets it before its effects are registered. Same height every call.
	if not rest_ready:
		_set_rest_band(u, sv)
	if gfx != null and gfx.has_method("add_ship"):
		var info := {"faction": str(u["fac"]), "cls": str(u["cls"]), "size": float(u["size"]), "squadron": bool(u["squadron"]), "flagship": bool(u["flagship"]), "code": sv.code}
		if bool(u.get("hunter", false)) and api != null and _R() != null and _R().B is Dictionary:
			var hunter = _R().B.get("hunter")
			if hunter is Dictionary:
				var kinds = hunter.get("scarKinds")
				info["hunter_scars"] = kinds if kinds is Array and not kinds.is_empty() else ["blast", "blast", "blast"].slice(0, clampi(int(hunter.get("scars", 0)), 0, 3))
		if title_backdrop:
			info["shielded"] = false   # issue 1434 (item 10): the backdrop never takes a hit, so it builds no shield skin
		if not sv.a4:
			info["meshes"] = sv.meshes   # A4 ships: fx finds the hull and its skin_<n> patches itself
		if not analysis.is_empty():
			info["hull_analysis"] = analysis
		gfx.add_ship(str(u["id"]), sv, info)
		# Registration has fitted the engines, lamps and mounts. Station-keeping
		# uses authored nozzles only. No hits or fragment queries run on the title.
		if title_backdrop and sv.attach != null:
			sv.attach.tm = null
			sv.attach.bvh_ranges.clear()
		sv.fx_engines = true   # G4 draws the engines at the hull's real nozzles: hide ShipView's guessed glows
		if movement != "brisk" and gfx.has_method("set_engine"):
			gfx.set_engine(str(u["id"]), ENGINE_IDLE)


func _music_accent(kind: String) -> void:
	if not title_backdrop and is_instance_valid(music):
		music.accent(kind)


func _music_feed() -> void:
	if music == null or V.is_empty():
		return
	var mine := 0
	var foes := 0
	var hp := 0.0
	var mhp := 0.0
	var flag := 1.0
	var close := 0
	var boss := false
	# Recompute from this view so an Eclipse ship that rises counts as alive again.
	# Undeployed reserves (treeOff) are already omitted by battle_api.view().
	var deployed: Array = V["units"].filter(func(u): return not u["squadron"] and not u.get("fled", false) and not u.get("treeOff", false))
	for u in deployed:
		if u["side"] == "player":
			var left := 0.0 if u["dead"] else float(u["hp"])
			hp += left
			mhp += float(u["maxHp"])
			if u["flagship"]:
				flag = left / maxf(1.0, float(u["maxHp"]))
			if not u["dead"]:
				mine += 1
			continue
		if not u["dead"]:
			foes += 1
			# the boss lift only in a real boss fight while its flagship lives (most fights have an enemy flagship)
			if u["flagship"] and boss_fight:
				boss = true
			for m in deployed:
				if m["side"] == "player" and not m["dead"] and hex_distance(m, u) <= 3:
					close += 1
					break
	music.feed({"close": close, "shots": music_hits, "hull": hp / maxf(1.0, mhp), "flagship": flag, "mine": mine, "enemy": foes, "boss": boss,
		"urgency": music.objective_urgency(V.get("obj"), deployed) if music.has_method("objective_urgency") else 0.0})   # issue 2034: a relay or transport on the edge lifts the music


# True hex steps between two units on the axial grid (rules.gd hdist); the music counts an enemy within 3 as close.
static func hex_distance(a: Dictionary, b: Dictionary) -> int:
	var best := 2147483647
	for x in a.get("foot", [a]):
		for y in b.get("foot", [b]):
			best = mini(best, _hex_d(int(x.q), int(x.r), int(y.q), int(y.r)))
	return best


func _display_snapshot(u: Dictionary) -> Dictionary:
	return {"hp": float(u["hp"]), "sh": (u["sh"] as Array).duplicate(),
		"shp": float(_z0(u.get("shp"))), "regenLock": bool(u.get("regenLock", false))}


# Issue 5273 (P1-03A): steady ivory split strictly for surviving player warships at 0 < 4 * displayed_hp <= maxHp.
static func critical_hull_active(u: Dictionary, displayed_hp: float) -> bool:
	if u.is_empty() or str(u.get("side", "")) != "player":
		return false
	if bool(u.get("squadron", false)) or str(u.get("cls", "")) == "Squadron":
		return false
	var max_hp := float(u.get("maxHp", 0.0))
	return max_hp > 0.0 and displayed_hp > 0.0 and 4.0 * displayed_hp <= max_hp


func _sync_critical_hull(id, unit_override: Dictionary = {}) -> void:
	var sv: ShipView = views.get(id)
	if not is_instance_valid(sv):
		return
	var u: Dictionary = unit_override if not unit_override.is_empty() else VU.get(id, {})
	if u.is_empty():
		sv.set_critical_hull(false)
		return
	var d: Dictionary = disp.get(id, {})
	var hp := float(d.get("hp", u.get("hp", 0.0)))
	var dead_now := sv.dead or sv.wreck or wrecked.has(id) or (not unit_override.is_empty() and bool(u.get("dead", false)))
	sv.set_critical_hull(not dead_now and critical_hull_active(u, hp))


func _sync(v: Dictionary) -> void:
	LOOK.battle_ssr(env, str(args.get("quality", "max")), v.get("units", []), _cinema_enabled(), _ssr_close)
	V = v
	_v_rev += 1
	_index_view()
	if _legend_state_sig() != _legend_sig: _legend_dirty = true
	_music_feed()
	for u in V["units"]:
		if not views.has(u["id"]):
			_make_view(u)
		var sv = views[u["id"]]
		disp[u["id"]] = _display_snapshot(u)
		sv.set_marker(u["side"] == "player")
		_sync_critical_hull(u["id"], u)
		if gfx != null and gfx.has_method("sync_ship"):
			var su: Dictionary = u.duplicate()
			if su.get("sec") == null:
				su["sec"] = {}
			gfx.sync_ship(str(u["id"]), su)
		if u["dead"]:
			if not sv.dead and not wrecked.has(u["id"]):
				sv.die(false)
			continue
		if not sv.busy():  # busy covers the settle: leave it to finish instead of snapping it
			var want: Vector3 = board.hex_world(u["q"], u["r"])
			if Vector2(sv.position.x - want.x, sv.position.z - want.z).length() > 0.5 or absf(angle_difference(sv.cur_yaw, ShipView.yaw_of(u["facing"]))) > 0.05:
				sv.snap_to(want, ShipView.yaw_of(u["facing"]))
				_set_rest_band(u, sv)
	_disp_gen += 1
	# Link after all views exist, including wings restored from a round snapshot.
	for u in V["units"]:
		if not bool(u["squadron"]):
			continue
		var wing: ShipView = views[u["id"]]
		_link_guard(wing, u)
		var wing_target: Dictionary = VU.get(u.get("wing_target", ""), {})
		wing.guard_has_target = not wing_target.is_empty() and not bool(wing_target.get("dead", false))
	_note_blast_lock(_announce_sync_lock and not _batch_skipped); _announce_sync_lock = false; _batch_skipped = false

func _sync_batch(v: Dictionary) -> void:
	_announce_sync_lock = true; _sync(v); _announce_sync_lock = false


# A wing still on its way (_wing_due) has no carrier to circle yet: its craft are flying to its own hex.
func _link_guard(wing: ShipView, u: Dictionary) -> void:
	var carrier: Dictionary = VU.get(u.get("wing_parent", ""), {})
	var circles: bool = not _wing_due.has(str(u["id"])) and carrier.get("side") == u["side"] and not bool(carrier.get("dead", false))
	wing.guard_carrier = views.get(carrier.get("id")) if circles else null


# ---------------------------------------------------------------- issue 4283: a launched wing arrives with its craft
# The wing's own models stay hidden until the first craft from the bay reaches its hex. A hidden wing has no marker or
# plate, and _unit_at skips it, so the player never clicks or shoots a hex that looks empty (issue 2499).

func _launch_wing(carrier_id: String, wing_id: String, hex: Vector3) -> void:
	gfx.launch(carrier_id, wing_id)
	var carrier = gfx.ship(carrier_id) if gfx.has_method("ship") else null
	var run: Dictionary = carrier.get_meta("launch_run", {}) if carrier is Object else {}
	var carrier_fac := str(VU.get(carrier_id, {}).get("fac", ""))
	if carrier_fac.is_empty():
		carrier_fac = str(VU.get(wing_id, {}).get("fac", ""))
	if run.is_empty():   # no bay to leave from, so no craft fly: the wing shows at once
		sfx.play("launch", {"pos": hex, "variant": carrier_fac})
		return
	_wing_due[wing_id] = run   # shared, not copied: the first craft's departure writes its real bay point and arrival
	(views[wing_id] as ShipView).visible = false
	# A hair after the craft leaves, so the cue reads the bay where that departure found it.
	_at_fx(float(run["leave"]) - float(gfx.now) + 0.001, func() -> void: sfx.play("launch", {"pos": run["p"], "variant": carrier_fac}))


func _step_wing_arrivals() -> void:
	for id: String in _wing_due.keys():
		if gfx == null or float(gfx.now) >= float(_wing_due[id]["arrive"]):
			_show_wing(id)


# Also called early, when the wing moves, fires or is hit before its craft have landed.
func _show_wing(id: String) -> void:
	if not _wing_due.erase(id) or not is_instance_valid(views.get(id)):
		return
	var wing: ShipView = views[id]
	wing.visible = true
	if not VU.has(id):
		return
	_link_guard(wing, VU[id])
	if VU[id].get("side") == "enemy" and _can_act():
		_refresh_ui()   # its red ring and the guns that bear on it were held back while it was hidden


# ---------------------------------------------------------------- the player loop: play batches, let the enemy think

func _runner() -> void:
	if _clock_opening: LoadClock.mark("opening_runner")
	busy = true
	var g := _gen
	while true:
		if _stale(g) or quitting or not is_inside_tree():
			return
		if _show_rules_halt():
			busy = false
			return
		while not _stale(g) and not quitting and is_inside_tree() and get_tree() != null and not _rules_halt_shown and (hold or get_tree().paused):
			if get_tree().paused:
				_clear_rev_buffer()
			await get_tree().process_frame
			if _stale(g) or quitting or not is_inside_tree():
				return
		if _stale(g) or quitting or not is_inside_tree():
			return
		if _rules_halt_shown:
			busy = false
			return
		if batches.is_empty():
			if api.phase == "enemy" and not ended:
				while not _stale(g) and not quitting and is_inside_tree() and get_tree() != null and (_threat_busy or get_tree().paused):
					if _threat_busy:
						_worker_owns_rules()
					await get_tree().process_frame
					if _stale(g) or quitting or not is_inside_tree():
						return
				if _stale(g) or quitting or not is_inside_tree():
					return
				var b = await _think()
				if _stale(g) or quitting or not is_inside_tree():
					return
				while not _stale(g) and not quitting and is_inside_tree() and get_tree() != null and get_tree().paused:
					await get_tree().process_frame
					if _stale(g) or quitting or not is_inside_tree():
						return
				if _stale(g) or quitting or not is_inside_tree():
					return
				if b != null:
					batches.append(b)
				continue
			busy = false
			if _clock_opening: LoadClock.mark("opening_handoff")
			if api.phase == "over" and not ended:
				await _end_flow()
				if _stale(g):
					return
			_after_batches()
			if _clock_opening: LoadClock.mark("opening_handoff_refresh")
			_refresh_ui()
			_frame_planning()
			if not _rev_buffer.is_empty():
				_replay_rev_buffer(g)
			if _clock_opening: LoadClock.mark("opening_input_wait")
			return
		var bt: Dictionary = batches.pop_front()
		if _clock_opening: LoadClock.mark("opening_batch")
		# only a batch with events is progress: a bot looping on commands that change nothing must still trip the watchdog
		if not (bt.get("events", []) as Array).is_empty():
			last_progress = Time.get_ticks_msec() / 1000.0
		_watch_hold = true
		await _play_batch(bt)
		if _stale(g):
			return
		_acting = ""
		if _clock_opening: LoadClock.mark("opening_sync")
		var live_us := _live_cpu_start()
		_sync_batch(bt["view"])
		_watch_hold = false
		_live_cpu_end(live_us, "batch.sync")
		live_us = _live_cpu_start()
		_refresh_ui()
		_live_cpu_end(live_us, "batch.refresh_ui")


func _think() -> Variant:
	var rules = api
	return await _think_batch(func() -> Dictionary:
		return {"events": rules.step(), "view": rules.view()}, true)


# The enemy and the replay bot use the same worker slot. The main thread plays the completed batch.
# detachable (issue 3107): collect reads only the rules object it captured, so a leave may hand the task off (_join_think);
# the bot's commands may touch the battle itself, so they are always waited on.
func _think_batch(collect: Callable, detachable := false) -> Variant:
	var gen := _gen
	var out := [null]
	thinking = true
	# Issue 3197: high priority. Death cuts, hull geometry and shield skins share the pool's low-priority lanes (one of four
	# threads in the cloud), and a turn queued behind a fleet's cuts never started: the bot's first move in seed 1000
	# battle 10 waited over 60 s and softlocked, and the export's bot run overran with "AI thinking". The rules come first.
	var tid := WorkerThreadPool.add_task(func() -> void: out[0] = collect.call(), true, "rules think")
	_think_tid = tid
	_think_detachable = detachable
	while _think_tid == tid and not WorkerThreadPool.is_task_completed(tid):
		await get_tree().process_frame
	if _think_tid != tid:
		return null
	var live_us := _live_cpu_start()
	_join_think()
	if _stale(gen) or quitting:
		_live_cpu_end(live_us, "rules_handoff")
		return null
	var np := _api_not_ported()
	if np != "" and api.phase != "halted":
		_error("NOT PORTED: " + np)
	if _decided():
		_submit_outcome()
	_live_cpu_end(live_us, "rules_handoff")
	return out[0]


func _cmd(f: Callable) -> bool:
	# a player command: the rules act at once, the picture follows
	if _orders_paused() or not _api_join() or busy or ended or api.phase != "player":
		return false
	_click_q = {}
	_clear_rev_buffer()
	var ok = f.call()
	var ev: Array = api.take_events()
	var np := _api_not_ported()
	if np != "" and api.phase != "halted":
		_error("NOT PORTED: " + np)
	if ev.is_empty() and not ok:
		if sel != "" and _reach_ver != int(api.version): _update_reach()
		return false
	if _decided():
		_submit_outcome()
	_play_command_batch({"events": ev, "view": api.view()})
	return bool(ok)


func _play_command_batch(batch: Dictionary) -> void:
	_plan_clear()   # issue 1589: once the rules have acted, a plan made before is stale
	batches.append(batch)
	_clear_overlay()
	_runner()
	_refresh_ui()   # issue 1589 (Ryan, Nov 22): the runner is now busy, so the card leaves while the event plays


# The enemy's step(), replay bot and threat map run on worker threads. A main-thread path that reads or changes the rules
# first calls _api_join(): it finishes a running threat map at once (its result is kept) and answers false while the enemy
# or bot is thinking, so the caller draws from the last view. _exit_tree drains both tasks.
var _think_tid := -1
var _threat_tid := -1


# Issue 3107: the enemy's step still thinking is handed off, never waited on (leaving mid AI turn held the leave frame about 5.5 s,
# from _exit_tree or any other leave that joins here). Its task reads only the rules object it captured, so it finishes
# on its own and reap_thinks joins it; _handed_off keeps this battle's own, for recovery_worker_active.
func _join_think() -> void:
	if _think_tid >= 0:
		if not _think_detachable or WorkerThreadPool.is_task_completed(_think_tid):
			WorkerThreadPool.wait_for_task_completion(_think_tid)
		else:
			_handed_off.append(_think_tid)
			_detach_think(_think_tid)
		_think_tid = -1
	thinking = false


var _handed_off: Array[int] = []
var _think_detachable := false   # issue 3107: the running think is the enemy's own step (see _think_batch)


# Issue 3107: a step this battle handed off that the reaper has not joined yet (it may still be changing the rules)
func handed_off_running() -> bool:
	_handed_off = _handed_off.filter(func(t: int) -> bool: return _detached_thinks.has(t))
	return not _handed_off.is_empty()


# Issue 3107: rules steps handed off by a battle that left while they ran. Each is joined once it completes (every frame
# while any is left), and the quit joins the rest before the engine exits: a task never joined keeps its lambda, and
# with it this script, until the engine frees it after the GDScript language (the abort 134 class).
static var _detached_thinks: Array[int] = []   # not GPU: task ids only


static func _detach_think(tid: int) -> void:
	_detached_thinks.append(tid)
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		reap_thinks(true)
		return
	if not tree.process_frame.is_connected(reap_thinks):
		tree.process_frame.connect(reap_thinks)
	if tree.root != null and not tree.root.tree_exiting.is_connected(_reap_thinks_at_exit):
		tree.root.tree_exiting.connect(_reap_thinks_at_exit)


# Joins every finished handed-off step (every one with block, waiting as long as it takes); returns how many are left.
static func reap_thinks(block := false) -> int:
	for tid in _detached_thinks.duplicate():
		if block or WorkerThreadPool.is_task_completed(tid):
			WorkerThreadPool.wait_for_task_completion(tid)
			_detached_thinks.erase(tid)
	if _detached_thinks.is_empty():
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null and tree.process_frame.is_connected(reap_thinks):
			tree.process_frame.disconnect(reap_thinks)
	return _detached_thinks.size()


static func _reap_thinks_at_exit() -> void:
	reap_thinks(true)


# Read the battle configuration once in _begin, before any worker runs.
func _api_battle_kind() -> String:
	var B = _R().B
	if B is Dictionary and B.get("cfg") is Dictionary:
		return str(B["cfg"].get("kind", ""))
	return ""


func _api_is_boss_battle() -> bool:
	if api != null and api.has_method("is_boss_battle"):
		return bool(api.is_boss_battle())
	var B = _R().B
	if B is Dictionary and B.get("cfg") is Dictionary:
		return API.RulesScript.is_boss_battle(B["cfg"])
	return false


# R78 Q18: the campaign marks its fifth run in scene args, without adding a rule or save field. Only that run's
# sector 3 boss gets dawn. A scenario may also ask for it outright (cfg.finale), for captures and fixtures.
func _api_battle_finale() -> bool:
	var B = _R().B
	if B is Dictionary and B.get("cfg") is Dictionary:
		var c: Dictionary = B["cfg"]
		if bool(c.get("finale", false)):
			return true
		var run = _R().RUN
		if str(c.get("kind", "")) == "boss" and run is Dictionary:
			return bool(args.get("finale", false)) and int(run.get("sector", 0)) == 3
	return false


func _api_tables() -> Dictionary:
	return _R().TB


var _admiral_at: Array = [0, ""]   # issue 4093: [the api's instance id, its admiral] from a read made with no worker running


func _api_admiral() -> String:
	if api == null:
		return ""
	# Issue 4093 (the _R() audit): the opening hail and an event's comms ask for the admiral while the threat map worker
	# owns the rules. The admiral never changes inside a battle, so they get the answer read before that worker started
	# (_begin reads it ahead of the threat prefetch), never api.R under the worker.
	if int(_admiral_at[0]) == api.get_instance_id() and _r_owner() != "":
		return str(_admiral_at[1])
	var r = _R()
	var id: String = str(r.RUN.get("admiral", "")) if r.RUN is Dictionary else ""
	_admiral_at = [api.get_instance_id(), id]
	return id


func _api_set_ai(level: String) -> void:
	if api.has_method("set_ai_level"):
		api.set_ai_level(level)
	else:
		_R().AI_LEVEL = level  # fallback until battle_api.set_ai_level() lands


func _api_not_ported() -> String:
	var np: String = _R().not_ported
	_R().not_ported = ""
	return np


static func _jt(x) -> bool:  # JS truthiness, as the rules' jt
	if x == null:
		return false
	match typeof(x):
		TYPE_BOOL: return x
		TYPE_INT: return x != 0
		TYPE_FLOAT: return x != 0.0 and not is_nan(x)
		TYPE_STRING: return x != ""
	return true


static func _z0(x) -> Variant:
	if x == null or (x is bool and not x) or ((x is int or x is float) and x == 0):
		return 0
	return x


# ---------------------------------------------------------------- the rules client (issue 1433)
# This block alone owns the two worker task ids. The rules API locks _enter/_leave around threat_both and every read
# (can_command too), so a read while the threat worker runs waits on the worker either way: a join or the mutex.
# - Pointer handlers (_on_hover, _on_click) set _ptr_depth. Inside them _api_join never waits: it answers false while the
#   worker runs, the reads answer from the last published result or "pending", and _ptr_stale asks the publish to refresh
#   the pointer (tip, panel, target) once the result lands.
# - _refresh_ui waits for the publish instead of reading the live API (its reads all lock the rules).
# - A click while the worker runs waits in the line and is revalidated before it is played (_press_stands, _click_replay).
# - _gen and retiring: a battle that has emitted finished (or been begun again) rejects its stale post-await work.
# Commands, keys and the HUD still call the blocking _api_join, which finishes the worker first (its result is kept).
var _ptr_depth := 0
var _ptr_stale := false
var _ptr_pos := Vector2(-1.0, -1.0)
var _click_q := {}   # the newest click still waiting. Each one in the line keeps its own (_click_replay).
var _gen := 0
var _audio_gen := 0
var _threat_gen := -1
var retiring := false


# true while a threat task is still running; a finished one is reaped (and published) here, without waiting
func _worker_owns_rules() -> bool:
	if _threat_tid < 0:
		return false
	if not WorkerThreadPool.is_task_completed(_threat_tid):
		_ptr_stale = true
		return true
	_threat_reap()
	return false


# reap the threat task once; publish only for this battle (the version check is in _threat_done)
func _threat_reap() -> void:
	WorkerThreadPool.wait_for_task_completion(_threat_tid)
	_threat_tid = -1
	if not _threat_out.is_empty():
		_threat_next = _threat_out[0]
	_threat_out = []
	if retiring or _threat_gen != _gen:
		_threat_busy = false
		return
	_threat_done()


# the non-blocking gate: may the main thread read the rules right now?
func _api_free() -> bool:
	if api == null or _worker_owns_rules():
		return false
	return not thinking


func _api_join() -> bool:
	if api == null:
		return false
	if _ptr_depth > 0:
		return _api_free()
	if _threat_tid >= 0:
		_threat_reap()
	return not thinking


# Issue 4093: every main-thread read of the rules object itself (api.R, which the API's lock does not cover) goes through
# _R(). In a debug build it first checks that no worker task of this battle owns the rules right now: the enemy's step or
# the bot's command (_think_tid), the threat map (_threat_tid), or a step handed off when the battle left (issue 3107).
# A read then would race the worker's writes, so it is counted and reported as an error. Release builds skip the check.
# r_audit counts every checked read and every violation for the checks (r_guard_4093_check.gd reads it after a bot battle).
static var r_audit := {"checked": 0, "violations": 0, "first": ""}


func _R():
	if OS.is_debug_build():
		r_audit["checked"] += 1
		var who := _r_owner()
		if who != "":
			r_audit["violations"] += 1
			if str(r_audit["first"]) == "":
				r_audit["first"] = who
			push_error("battle.gd read api.R while %s owns the rules" % who)
	return api.R


# which worker task of this battle owns the rules now ("" when none does); reads task state only and changes nothing
func _r_owner() -> String:
	if _think_tid >= 0 and not WorkerThreadPool.is_task_completed(_think_tid):
		return "the rules think task"
	if _threat_tid >= 0 and not WorkerThreadPool.is_task_completed(_threat_tid):
		return "the threat map task"
	for t in _handed_off:
		if _detached_thinks.has(t) and not WorkerThreadPool.is_task_completed(t):
			return "a rules step handed off when the battle left"
	return ""


func _stale(g: int) -> bool:
	return retiring or g != _gen or not is_inside_tree()


# issue 1519: the load's warm-up after an await: a newer build or a stop_build (leaving, main.gd _retire_battle) moved
# _build_gen on, or the battle is out of the tree, or it is parked switched off in the tree while main.gd frees it in
# slices behind the title (its awaits still wake there)
func _left(build_gen: int) -> bool:
	return build_gen != _build_gen or Parked.is_parked(self)


# mark the battle retired before finished goes out: post-await work from it is rejected from here on
func _retire() -> void:
	_close_round_writer()
	retiring = true
	_clear_comms()
	_reset_battle_lens()
	if _death_dof and cam != null:
		cam.set_close_dof(false)
	_deployment_api = null
	_gen += 1
	_clear_queued_inputs()


func _finish(r: Dictionary) -> void:
	_retire()
	finished.emit(r)


func _settle_retreat(g: int) -> void:
	while (_threat_busy or _threat_tid >= 0) and not _stale(g):
		_worker_owns_rules()
		if _threat_busy or _threat_tid >= 0:
			await get_tree().process_frame
	if _stale(g):
		return
	result = {"result": "retreat", "rounds": int(V["round"]), "errors": errors.duplicate(), "secs": Time.get_ticks_msec() / 1000.0 - t_start, "view": V}
	_play_log_out("retreat")
	_finish(result)


# issue 1434: how long the last battle's _exit_tree took on the main thread, and whether it left a build part way
static var last_exit_us := 0
static var last_exit_mid_build := false
static var last_exit_id := 0   # which battle the two above belong to (the bench ties them to the backdrop it clicked away from)


func _exit_tree() -> void:
	_free_tip_pulse_panel()
	_close_round_writer()
	var t_exit := Time.get_ticks_usec()
	# Unbind retiring painted meshes while they still own their materials.
	MESH_RETIRE.detach_tree(self)
	# Issue 3055 (outside check on PR 3079): a parked stage gave the scale back in park_stage. Freed later (a Battle AA
	# change drops it behind the next battle, sliced), the viewport's FSR 2.2 is that battle's, so it is left alone.
	if not stage_parked and not title_backdrop:
		LOOK.apply_roughness_limiter(false)
		if get_viewport() != null and get_viewport().scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2:
			restore_render_scale(get_viewport())   # issue 1780: the menu and map after an FSR 2.2 battle
	_drop_staged_ship()
	_drop_warm_arc()
	_end_ssil_warm()
	var had_stage_paint := stage.paint_prime_active_count() > 0
	stage.stop()
	A4P.retire_pending(get_instance_id())
	_build_gen += 1   # issue 1518: a build still awaiting stops at its next step (quit or leave mid-load)
	last_exit_mid_build = not _inst_tasks.is_empty() or _preload.values().has(null) or not _hull_analyses.is_empty() or _room_tid >= 0 or _paint_tid >= 0 or had_stage_paint
	_retire_room_task()
	_retire_paint_prime()
	_retire_hull_analysis()
	_drop_preload()   # issue 1434: a build stopped part way hands its running loads and instances on, no wait
	# exit synchronisation stays: drain both tasks, then clear the flags they own
	retiring = true
	_gen += 1
	if _threat_tid >= 0:
		WorkerThreadPool.wait_for_task_completion(_threat_tid)
		_threat_tid = -1
	_threat_busy = false
	_join_think()   # issue 3107: hands a step still thinking off instead of waiting on it
	# issue 1204: the per-hull look copies are keyed by this battle's materials; drop them so a run does not grow them.
	# Issue 3055: not for a parked stage. Its slices can end mid-load of the next battle, whose copies the cache holds by
	# then; ordinary copies go at park_stage or this exit. The kept stage owns its model paint separately.
	if not stage_parked:
		ShipView.clear_look_cache()
		# Issue 3055: after a retired battle or title backdrop frees its ship meshes at frame end, drop its dead
		# room-partition and geometry entries so 4K hull textures and buffers leave VRAM instead of accumulating.
		preload("res://fx/fx_hull.gd").prune_dead.call_deferred()
	last_exit_us = Time.get_ticks_usec() - t_exit
	last_exit_id = get_instance_id()


# Reduce flashing and Screen shake (settings, and the battle menu): reach G4's fx live
var reduce_flashing := false
var shake_scale := 1.0


var _title_sky_comfort: Array = []


func _title_sky_options() -> Dictionary:
	_title_sky_comfort = [reduce_motion, reduce_flashing]
	return {"stage": 1, "reduce_motion": reduce_motion, "reduce_flashing": reduce_flashing}


func set_fx_opts(rf: bool, sh: float) -> void:
	set_comfort(reduce_motion, rf, sh)


func set_comfort(motion: bool, flashing: bool, shake: float) -> void:
	var update_sky := _title_sky_comfort != [motion, flashing]
	reduce_motion = motion
	if hud is HUD:
		hud.comms_still = motion
	for view in views.values():
		if is_instance_valid(view):
			view.calm = motion
	if gfx != null and "reduce_motion" in gfx:
		gfx.reduce_motion = motion
	reduce_flashing = flashing
	shake_scale = shake
	if world != null:
		if title_backdrop:
			if update_sky: world.apply_sky_preview(_title_sky_options())
		else:
			world.set_sky_accessibility(reduce_motion, reduce_flashing, float(gfx.now) if gfx != null else 0.0)
	if gfx != null:
		if "reduce_flashing" in gfx:
			gfx.reduce_flashing = flashing
		if "shake_scale" in gfx:
			gfx.shake_scale = shake


# Every bright flash the scene itself asks for (ramming, blink, risen wrecks, nova, launches) goes through G4's
# fx budget (3 counted flashes per rolling second, none in reduce mode: fx.pop draws a ring and a glow instead). The old
# placeholder sprite only draws when G4's fx is missing, under the same rules.
var _stub_flashes: Array = []


func _flash(p: Vector3, size: float, col: Color, dur := 0.35, delay := 0.0, light := true) -> void:
	if gfx != null and gfx.has_method("pop"):
		var T: float = float(gfx.now) + delay
		gfx.pop(p, T, col, size * 0.5, 3.0, Vector3.UP, clampf(dur * 0.5, 0.1, 0.4))
		if light and gfx.has_method("light"):
			gfx.light(p, T, dur, 2.0, col, 0)
		return
	if reduce_flashing:
		return
	var now := Time.get_ticks_msec() / 1000.0 + delay
	_stub_flashes = _stub_flashes.filter(func(t): return now - float(t) < 1.0)
	if _stub_flashes.size() >= 3:
		return
	_stub_flashes.append(now)
	fx.flash(p, size, col, dur, delay, light)


func _error(m: String) -> void:
	errors.append(m)
	push_warning(m)


var _rules_halt_shown := false


func _show_rules_halt() -> bool:
	if _rules_halt_shown: return true
	if api == null or api.phase != "halted" or thinking or _worker_owns_rules() or not is_instance_valid(hud):
		return false
	_show_recovery("The rules hit an error. This battle cannot continue.", "Rules error: " + str(api.halted))
	return true


func _stop_before_battle(reason: String) -> void:
	if bot or showcase:
		_error(reason)
		if bot: _finish.call_deferred({"result": "load_error", "errors": errors.duplicate()})
		return
	_show_recovery("Battle data could not load. Verify or reinstall the game.", reason)


func _show_recovery(message: String, reason: String) -> void:
	_rules_halt_shown = true
	_gen += 1  # invalidate any playback and rules reads still awaiting a frame
	_build_gen += 1
	_end_ssil_warm()
	_clear_queued_inputs()
	if is_in_group("battle_loading"): remove_from_group("battle_loading")
	_clear_comms()
	_error(reason)
	board.set_process_unhandled_input(false)
	cam.keyboard_enabled = false
	hud.loading(false)
	hud.add_log(reason, "s")
	hud.show_menu("Battle stopped", [["Return to title", "halt_exit"], ["Copy a problem report", "report"]],
		0, message + ("\n\nContinue uses your last saved checkpoint." if in_campaign else "") + "\n\n" + reason)


# Watch only automatic work for a player: planning, deployment and open decisions can wait indefinitely.
func _watch_progress(now: float) -> bool:
	if ended or quitting or retiring or showcase or api == null:
		return false
	if _rules_halt_shown and not bot: return true
	# Windows ticks include sleep. Count time up to the previous frame, even if the PC slept
	# just short of a real timeout. A progress update between frames takes precedence.
	var gap := now - maxf(_last_watch, last_progress)
	_last_watch = now
	if not bot and last_progress > 0.0 and gap > softlock_s:
		last_progress += gap
	if not bot and (hold or _battle_modal_open() or not (busy or opening or warming or thinking or _threat_busy or api.phase == "enemy")):
		last_progress = now
		return false
	if warming and _window_held():
		last_progress = now
		return false
	if last_progress <= 0.0 or now - last_progress <= softlock_s:
		return false
	var why := "softlock: no progress for %d s (phase %s, busy %s, round %s)" % [int(softlock_s), str(api.phase), str(busy), str(V.get("round"))]
	if not bot:
		_show_recovery("Battle stopped responding. You can return to the title.", why)
	else:
		_error(why)
		ended = true
		result = {"result": "softlock", "rounds": int(V.get("round", 0)), "errors": errors.duplicate(), "secs": now - t_start}
		_finish(result)
	return true


# Issue 4274: a minimised window draws nothing, so a load waiting on frame_post_draw waits for the player, not on a fault.
# The headless display never draws and never waits on that signal: its battles keep the watchdog.
func _window_held() -> bool:
	return DisplayServer.get_name() != "headless" and not DisplayServer.window_can_draw()


func recovery_worker_active() -> bool:
	return handed_off_running() or (_think_tid >= 0 and not WorkerThreadPool.is_task_completed(_think_tid)) or (_threat_tid >= 0 and not WorkerThreadPool.is_task_completed(_threat_tid))


# Keep the battle alive for its worker, but remove its rendering from the shared title viewport immediately.
func park_for_recovery() -> void:
	stop_build()
	_retire_audio(true)
	quitting = true
	process_mode = Node.PROCESS_MODE_DISABLED
	hide()
	if is_instance_valid(hud): hud.hide()
	if is_instance_valid(cam) and cam.is_current(): cam.clear_current(false)
	if is_instance_valid(_world_environment):
		_world_environment.environment = null
		_world_environment.compositor = null


func wait(ms: float, skippable_cut := false) -> void:
	var timer := get_tree().create_timer(maxf(ms, 1.0) / 1000.0 * speed, false)
	if skippable_cut:
		_shot_cut_timer = timer
	await timer.timeout
	if _shot_cut_timer == timer:
		_shot_cut_timer = null


# Leave room for hit pauses, kill slow-mo and a late death cut, even if FX stops stepping.
const FX_WAIT_GRACE_S := 6.0


func _await_fx(at: float, settled := Callable()) -> bool:
	var effects = gfx
	var gen := _gen
	var limit_ms := ceili((maxf(at - float(effects.now), 0.0) + FX_WAIT_GRACE_S) * 1000.0)
	var elapsed_ms := 0
	var prev_ms := Time.get_ticks_msec()
	while not _stale(gen) and not quitting and is_inside_tree() and is_instance_valid(effects) and gfx == effects:
		var now_ms := Time.get_ticks_msec()
		var tree := get_tree()
		if tree == null:
			return false
		if not tree.paused:
			elapsed_ms += maxi(0, now_ms - prev_ms)
		prev_ms = now_ms
		if float(effects.now) >= at and (not settled.is_valid() or bool(settled.call())):
			return true
		if elapsed_ms >= limit_ms:
			break
		await tree.process_frame
		if _stale(gen) or quitting or not is_inside_tree():
			return false
	return false


# The round budget (presentation only, outcomes unchanged): past 5 s of a round's enemy time the rest of its turn speeds
# up smoothly, to 0.3 of the pace by 9 s, and never below ACTION_FLOOR (_action_speed).
# Stream B (806233f): the sector 3 excess is the enemy phase of 12 to 14 ships,
# so the 20-ship sector 3 fight's worst round comes down toward 12 s (was 8 s to 0.35 by 13 s: 14.3 s worst).
const BUDGET_FROM := 5.0
const BUDGET_FULL := 9.0
const BUDGET_FLOOR := 0.3


static func _round_budget_k(used: float) -> float:
	if used <= BUDGET_FROM:
		return 1.0
	return lerpf(1.0, BUDGET_FLOOR, clampf((used - BUDGET_FROM) / (BUDGET_FULL - BUDGET_FROM), 0.0, 1.0))


# Playtest 9 note 017 (issue 4456): crowd, tail, round budget and volley steps used to stack, to 0.043 on a late multi-gun
# volley. One resolver now owns them. Unless you hurry the enemy, nothing plays below ACTION_FLOOR (2.5 times speed).
const ACTION_FLOOR := 0.40
const ACTOR_EVENTS := ["activation", "fire", "move", "ram", "ability", "blink", "command"]   # these name who is acting


# How fast one action plays (a duration multiplier). base_speed carries the crowd, tail and budget steps. followup is a
# later volley of the same activation. A move and a nova always take your own Speed setting, and so does everything a
# boss, a Hunter, a flagship or a two-hex capital does. Your own ships keep their quicker later volleys.
func _action_speed(u: Dictionary, kind: String, base_speed: float, skipping: bool, followup := false) -> float:
	if skipping:
		return minf(user_speed, float(PACE["skip"]))
	if kind in ["move", "nova"] or (_carries_weight(u) and not (followup and str(u.get("side", "")) == "player")):
		return user_speed
	return clampf(base_speed * (float(PACE["volley"]) if followup else 1.0), minf(ACTION_FLOOR, user_speed), user_speed)


# The view's flagship mark covers bosses and your own flagship too.
static func _carries_weight(u: Dictionary) -> bool:
	return bool(u.get("flagship", false)) or bool(u.get("boss", false)) or bool(u.get("hunter", false)) or bool(u.get("two_hex", false))


func _enemy_pace_k() -> float:
	var n := 0
	for u in V["units"]:
		if u["side"] == "enemy" and not u["squadron"] and not u["dead"]:
			n += 1
	return minf(1.0, maxf(float(PACE["bigMin"]), sqrt(float(PACE["bigRef"]) / maxf(1.0, n))))


func _player_pending() -> int:
	var n := 0
	for u in V["units"]:
		if u["side"] == "player" and not u["squadron"] and not u["dead"] and not u["activated"] and not u["active"]:
			n += 1
	return n


var dying := {}               # units that die in the batch being played (their killing volley waits for its impacts)
var _deaths_left := 0         # issue 1238: death events still to play in this batch, so several kills overlap
const DEATH_GROUP_BOUNDARIES := VOLLEY.DEATH_GROUP_BOUNDARIES   # foreground actions begin a new resolution (battle_volley_math.gd)
var _death_hits := {}        # this batch only: exact hit by int stamp, or last hull hit by String target id
var _fatal_hit_stamps := {}  # exact killing contacts, not every hit on a ship that eventually dies this batch
var _batch_death_causes := {} # issue 4382: dying unit id -> the cause its death will play, known before its killing shot
var _batch_dead := {}        # units already destroyed during the current playback batch
var _batch_status_seen := {} # deduplicates status_apply / burning callouts per (unit, status) within one batch
var _batch_callout_seen := {} # consolidates legacy + structured revival/death_save/reflect/self_burn floats per batch


func _reset_batch_callouts() -> void:
	_batch_dead.clear()
	_batch_status_seen.clear()
	_batch_callout_seen.clear()
	_nova_empty = false


func _play_batch(bt: Dictionary) -> void:
	var live_us := _live_cpu_start()
	var gen := _gen
	var evs: Array = bt["events"]
	_view_cause = view_causes(evs)
	var enemy := false
	dying.clear()
	_death_hits.clear()
	_fatal_hit_stamps.clear()
	_batch_death_causes.clear()
	_reset_batch_callouts()
	_batch_skipped = false
	_deaths_left = 0
	var death_group_ends := {}
	var last_death := -1
	var wings := {}
	for index in evs.size():
		var e: Dictionary = evs[index]
		if last_death >= 0 and e["t"] in DEATH_GROUP_BOUNDARIES:
			death_group_ends[last_death] = true
			last_death = -1
		if e["t"] == "activation" and e["side"] == "enemy":
			enemy = true
		if e["t"] == "death" and e.get("unit") != null:
			dying[str(e["unit"])] = true
			_batch_death_causes[str(e["unit"])] = view_cause_peek(str(e.get("cause", "blast")), str(e["unit"]))
			if e.get("hit_stamp") != null:
				_fatal_hit_stamps[e["hit_stamp"]] = true
			_deaths_left += 1
			last_death = index
		if e["t"] == "wing":
			wings[str(e["unit"])] = true
	if last_death >= 0:
		death_group_ends[last_death] = true
	# F1: reinforcements are ships that appear in the next view without a launch (the rules' mid-battle event, R42's
	# Hunter reinforcements): they get a banner, a camera nudge and a pulse when their round begins
	var arrivals: Array = []
	if not VU.is_empty() and not showcase:
		for u in (bt["view"] as Dictionary).get("units", []):
			if not VU.has(u["id"]) and not views.has(u["id"]) and not u["squadron"] and not wings.has(str(u["id"])) and not u["dead"]:
				arrivals.append(u)
	speed = user_speed
	var t_batch := game_t
	if enemy and not bot and not showcase and _player_pending() == 0 and tail_round != int(V.get("round", 0)):
		# F1: every one of your ships has acted and the enemy plays out the rest of the round: say so once, big
		tail_round = int(V.get("round", 0))
		hud.banner("Enemy turn", Color("#c4a4ff"), 0.8)
	var base_speed := user_speed
	if enemy:
		base_speed = (float(PACE["enemy"]) if _player_pending() > 0 else float(PACE["tail"])) * _enemy_pace_k()
	var actor := {}   # issue 4456: whoever acted last sets the pace, so a boss's kill plays at the boss's weight
	var i := 0
	var pre := {}   # F1: event indexes already played (your wings' moves, flown together)
	var echo_skip := {}   # issue 3775: event indexes of rules summary floats a volley already drew (volley_echoes)
	# Pre-scan structured events so legacy rules floats emitted before a buffered structured event are suppressed too.
	for sidx in evs.size():
		if str((evs[sidx] as Dictionary).get("t", "")) in ["heal", "reflect", "self_burn", "death_save"]:
			for sk in _structured_echoes(evs, sidx):
				echo_skip[sk] = true
	var blasts := blast_leads(evs)   # issue 4554: hit index -> the blast that threw it
	var death_group: Array[Dictionary] = []
	_live_cpu_end(live_us, "batch.setup")
	while i < evs.size():
		var e: Dictionary = evs[i]
		if pre.has(i):
			i += 1
			continue
		if echo_skip.has(i):   # issue 3775: a volley's own rules summary float after its group: heard, never drawn twice
			_voice_event(e)
			i += 1
			continue
		if enemy:
			if e["t"] in ["round", "side"]:
				actor = {}
			elif e["t"] in ACTOR_EVENTS:
				actor = VU.get(str(e.get("unit")), actor)
			var rnd := int(V.get("round", 0))
			var used := float(pace_enemy.get(rnd, 0.0)) + game_t - t_batch - float(move_s_round.get(rnd, 0.0))
			speed = _action_speed(actor, "turn", base_speed * _round_budget_k(used), skip)
		if e["t"] in ["fire", "hit", "death", "fled"]:
			_show_wing(str(e.get("unit", "")))
			_show_wing(str(e.get("target", "")))
		if e["t"] == "activation" and str(e.get("side", "")) == "player" and _is_wing(e["unit"]) and not args.has("wings-apart"):
			await _wings_together(evs, i, pre)
			if _stale(gen):
				return
		if e["t"] == "fire":
			var j := volley_end(evs, i)
			# issue 3775: the rules' own summary floats for this volley repeat numbers its hits already drew; drop
			# exactly those (in the group or trailing it), never another volley's label with the same text
			var echoes := volley_echoes(evs, i, j)
			var grp: Array = []
			for k in range(i + 1, j):
				if not echoes.has(k) and not echo_skip.has(k):
					grp.append(evs[k])
			for k in echoes:
				if int(k) >= j:
					echo_skip[int(k)] = true
			var tf := game_t
			# issue 1448 (Artoo): a volley's hits are grouped here and never reach _play_event, so they are counted for the
			# music now, in batch order, before any delayed impact can land after the next round's reset
			for g in grp:
				if g["t"] == "hit" and not g.get("shield_short", false):
					music_hits += 1
			_voice_event(e)
			for g in evs.slice(i + 1, j):   # the voice still hears every event, the dropped summary floats included
				_voice_event(g)
			_chain_next_fire = _has_chained_fire(evs, j, str(e["unit"]))
			await _play_fire(e, grp)
			_chain_next_fire = false
			if _stale(gen):
				return
			_tip_completed(e)
			if enemy:
				pace_kind["fire"] = float(pace_kind.get("fire", 0.0)) + game_t - tf
			i = j
			continue
		var te := game_t
		if e["t"] == "death":
			death_group.append(e)
			# Let the resolution's hits and wreck anchors land before starting the overlapping death tells.
			if not death_group_ends.has(i):
				i += 1
				continue
		if e["t"] == "move":
			# issue 1581: a Burn and fire (the move, then its volley) hands the volley's target to the move, so the guns
			# turn while the hull brakes
			for j2 in range(i + 1, evs.size()):
				var e2: Dictionary = evs[j2]
				if e2["t"] in ["move", "activation", "undo", "round"]:
					break
				if e2["t"] == "fire" and str(e2.get("unit", "")) == str(e["unit"]):
					move_aim[str(e["unit"])] = {"target": str(e2["target"]), "slot": int(e2["weapon"]) if e2.get("weapon") != null else -1,
						"wid": str(e2.get("weapon_id", "")), "n": maxi((e2.get("shots", []) as Array).size(), 1)}
					break
		var breaking_hit: bool = e["t"] == "hit" and _standalone_hit_breaks_shield(evs, i)
		if e["t"] == "hit":
			for hk in hit_echoes(evs, i):
				echo_skip[hk] = true
			var blast := int(blasts.get(i, -1))
			if blast >= 0 and not pre.has(blast):   # issue 4554: the blast goes off, then its victims take the hits
				pre[blast] = true
				await _play_event(evs[blast], bt["view"])
				if _stale(gen):
					return
		_mend_voiced = e["t"] == "ability" and _mend_follows(evs, i)
		_nova_empty = e["t"] == "ability" and str(e.get("ab", "")) == "nova" and not _nova_hits_follow(evs, i)
		if _clock_opening: LoadClock.mark("opening_event:" + str(e["t"]))
		if e["t"] == "death" and death_group.size() > 1:
			await _play_death_group(death_group, bt["view"])
		else:
			await _play_event(e, bt["view"], breaking_hit)
		_nova_empty = false
		if e["t"] == "death" and not _stale(gen):
			await _hold_big_break(death_group)
		if e["t"] == "death":
			death_group.clear()
		if _stale(gen):
			return
		_tip_completed(e)
		if e["t"] == "round" and not arrivals.is_empty():
			await _arrive(arrivals)
			if _stale(gen):
				return
			arrivals = []
		if enemy:
			pace_kind[str(e["t"])] = float(pace_kind.get(str(e["t"]), 0.0)) + game_t - te
		i += 1
	if not arrivals.is_empty():
		await _arrive(arrivals)
		if _stale(gen):
			return
	# issue 4212 P0: any cut still held when the activation ends lets go here (not only a chain), so plates and
	# letterbox never stay locked out; a kill cut-in keeps its own hold and lets go on its timer (6.6)
	if not cine_saved.is_empty() and kill_hold_until < 0.0:
		_cine_release()
	if not bot and not showcase and not _flag_hull_warned:
		_flag_hull_warned = _flagship_hull_alarm(bt["view"])
	if enemy:
		tip_enemy_done = true
		var ta := game_t
		await wait(float(PACE["aiEnd"]))
		if _stale(gen):
			return
		pace_kind["aiEnd"] = float(pace_kind.get("aiEnd", 0.0)) + game_t - ta
		_end_enemy_follow()
		hud.set_chip("")
		hud.set_phase("", "")
		if skip:
			plog.hurries += 1
		var rk := int(V.get("round", 0))
		pace_enemy[rk] = float(pace_enemy.get(rk, 0.0)) + game_t - t_batch
		if args.has("pace-trace"):
			var kinds_b := {}
			for e2 in evs:
				kinds_b[str(e2["t"])] = int(kinds_b.get(str(e2["t"]), 0)) + 1
			print("[pace] round %d batch %.2f s speed %.2f events %s" % [rk, game_t - t_batch, speed, JSON.stringify(kinds_b)])
	_batch_skipped = skip
	skip = false   # issue 4530: a hurry ends with the batch it was given to. One given while the enemy thinks waits for its batch
	speed = user_speed
	_death_hits.clear()
	# Issue 2366: the batch view brings recovered shields back online. Read the displayed pool before _sync replaces it.
	if sfx != null:
		for u in bt["view"].get("units", []):
			var id: String = u["id"]
			if not disp.has(id) or not is_instance_valid(views.get(id)) \
				or u.get("dead", false) or u.get("fled", false) or u.get("shieldOff", false):
				continue
			sfx.shield_recovery(_pos(id), float(disp[id]["shp"]), float(_z0(u.get("shp"))))


func _pos(id) -> Vector3:
	var ship = views.get(id)
	if is_instance_valid(ship):
		return (ship as ShipView).visual_position()
	return Vector3.ZERO


# The visual centre of a two-hex ship lies between terrain cells. Send the
# occupied cell centres separately so either end can trigger the storm patch.
func _emit_storm_drain(unit_id: String, batch_view := {}) -> void:
	var unit: Dictionary = VU.get(unit_id, {})
	for row in batch_view.get("units", []):
		if row["id"] == unit_id:
			unit = row
			break
	if unit.is_empty():
		return
	var footprint := PackedVector3Array()
	for cell in unit.get("foot", [unit]):
		footprint.append(board.hex_world(cell.q, cell.r))
	storm_drained.emit(_pos(unit_id), unit_id, footprint)


func _name(id) -> String:
	return str(VU[id]["name"]) if VU.has(id) else "?"


# issue 1524: the ship a "command" event pulses: the unit it names (an enemy boss), else that side's living flagship.
# The player's flagship is the rules' pflag (the run's flagUid; the view's "flagship" marks enemy objectives and bosses),
# read through api.unit (no rules state is written); a view flagship of that side stands in when none is flagged.
func _command_ship(e: Dictionary) -> String:
	if e.get("unit") != null and VU.has(e["unit"]):
		return str(e["unit"])
	var side := str(e.get("side", ""))
	var spare := ""
	for id in VU:
		var u: Dictionary = VU[id]
		if str(u.get("side", "")) != side or bool(u.get("dead", false)) or bool(u.get("squadron", false)):
			continue
		var ru = api.unit(str(id)) if api != null and api.has_method("unit") else null
		if ru is Dictionary and _jt(ru.get("pflag")):
			return str(id)
		if spare == "" and bool(u.get("flagship", false)):
			spare = str(id)
	return spare


# Warn once per battle, when the presented flagship first survives below a quarter hull.
func _flagship_hull_alarm(view: Dictionary) -> bool:
	if api == null or not api.has_method("unit"):
		return false
	for u in view.get("units", []):
		if u["side"] != "player" or u.get("dead", false):
			continue
		var raw = api.unit(str(u["id"]))
		if raw is Dictionary and _jt(raw.get("pflag")):
			var hp := float(u.get("hp", 0.0))
			if hp > 0.0 and hp <= 0.25 * float(u.get("maxHp", 0.0)):
				sfx.play("evt_hull_alarm")
				return true
	return false


func _side(id) -> String:
	return str(VU[id]["side"]) if VU.has(id) else "enemy"


func _who(id) -> String:
	return "p" if _side(id) == "player" else "e"


var voice = null   # story hook: godot/story/battle_voice.gd (null when the story folder is missing)


func _clear_comms() -> void:
	if is_instance_valid(hud) and hud is HUD and is_instance_valid(hud.comms):
		hud.comms.clear()


func _captain_comms(id: String) -> Dictionary:
	var cap = VU.get(id, {}).get("captain")
	if not cap is Dictionary or cap.is_empty():
		return {}
	return {"id": str(cap.get("captain_id", id)), "name": str(cap.get("full_name", "Captain")),
		"callsign": str(cap.get("callsign", "")), "face": CommsFaces.captain(cap)}


func _admiral_comms() -> Dictionary:
	var id := _api_admiral()
	if id.is_empty():
		return {}
	var adm: Dictionary = TBL.get("ADMIRALS", {}).get(id, {})
	return {"id": id, "name": str(adm.get("n", id)), "callsign": str(adm.get("callsign", "")),
		"face": CommsPortraits.face(id)}


func _send_comms(kind: int, speaker: Dictionary, line: String) -> bool:
	if showcase or retiring or ended or speaker.is_empty() or line.is_empty():
		return false
	if not (is_instance_valid(hud) and hud is HUD and is_instance_valid(hud.comms)):
		return false
	hud.comms_still = reduce_motion
	hud.comms.enqueue(kind, speaker, line)
	return true


func _comms_hail(text: String) -> void:
	var start := text.find(': "')
	var line := text.substr(start + 3).trim_suffix('"') if start >= 0 else text
	_send_comms(CommsKind.HAIL, _admiral_comms(), line)


func _comms_section_losses(events: Array) -> void:
	var losses := {}
	for e in events:
		if e.get("t") != "section_down":
			continue
		var id := str(e["unit"])
		var names: Array = losses.get_or_add(id, [])
		var label := str({"prow": "prow", "mid": "midsection", "eng": "engines"}.get(e["section"], ""))
		if label != "" and not names.has(label):
			names.append(label)
	var selected := sel if sel != "" else inspect
	for id in losses:
		var names: Array = losses[id]
		if names.is_empty():
			continue
		var line := " and ".join(PackedStringArray(names)) if names.size() < 3 else "prow, midsection and engines"
		_send_comms(CommsKind.SELECTED_LOSS if id == selected else CommsKind.OTHER_LOSS, _captain_comms(id),
			line.left(1).to_upper() + line.substr(1) + " destroyed.")


func _comms_kill(e: Dictionary, batch_view: Dictionary) -> void:
	var by = e.get("by")
	if by == null or _side(by) != "player":
		return
	var target_id := str(e["unit"])
	var target: Dictionary = VU.get(target_id, {})
	# Use the completed batch's view for the victim. A Legion ship that will rise is a knockdown, not a kill.
	for u in batch_view.get("units", []):
		if u.get("id") == target_id:
			target = u
			break
	if target.get("side") != "enemy" or target.get("squadron", false) or target.get("rising") != null:
		return
	_send_comms(CommsKind.KILL, _captain_comms(str(by)), "%s destroyed." % str(target.get("name", "Enemy ship")))


# Issue 4153: the one table of which cue each of these rules events plays, as [cue, gain, rate]. "by" names the event field
# that picks the row and "" is the row for any other value, so a kind the rules add later is heard, never silent.
# The rest of the battle's sounds belong to their pictures (shots, hits, deaths, moves) and are not listed here.
# audio/test/audio_pr_a_4153_check.gd holds the table against rules.gd STRUCTURED_EVENT_TYPES and the cue table.
const EVENT_CUES := {
	"heal": {"": ["shd_raise", 0.45, 0.85]},
	"shield_regen": {"": ["shd_raise", 0.55, 1.0]},
	"status_apply": {"by": "kind", "acid": ["acid_sizzle", 0.75, 1.0], "ion": ["hit_ion", 0.45, 1.0],
		"marked": ["ui_select", 0.7, 1.0], "shred": ["patter_hull", 0.5, 1.0], "": ["boom_s", 0.3, 1.0]},
	"aoe_blast": {"by": "kind", "ionpulse": ["hit_ion", 0.85, 1.0], "arcs_warm": ["hit_ion", 0.70, 1.0],
		"chain_boom": ["boom_m", 0.90, 1.0], "pyre_nova": ["boom_m", 0.90, 1.0], "": ["boom_s", 0.85, 1.0]},
	"reflect": {"": ["hit", 1.0, 1.0]},   # played through sfx.impact, which swaps in the struck hull's own material
	"self_burn": {"by": "source", "burn_stays": ["acid_sizzle", 0.70, 1.0], "": ["boom_s", 0.45, 1.0]},
	"death_save": {"by": "kind", "fold_miss": ["phase", 0.70, 1.0], "": ["shd_raise", 0.60, 1.0]},
	"fled": {"": ["ui_map_fleet_jump", 1.0, 1.0]},
	"command_warning": {"": ["ui_alert", 1.0, 1.0]},
	"command": {"by": "side", "player": ["ui_command_issue", 1.0, 1.0], "": ["ui_alert", 1.0, 1.0]},
	"burning": {"": ["burn_tick", 0.3, 1.0]},
	"tick": {"by": "kind", "fire": ["burn_tick", 0.3, 1.0], "acid": ["acid_sizzle", 0.5, 1.0],
		"storm": ["hit_ion", 0.45, 1.0], "tidal": ["burn_tick", 0.3, 0.75], "": ["burn_tick", 0.3, 1.0]},
}


const OWN_HULL_EVENTS := ["tick", "burning", "status_apply", "self_burn"]   # issue 4765: these name no faction, the ship they are on does


# [cue, gain, rate] for an event, or [] when the table does not voice it.
static func event_cue(e: Dictionary) -> Array:
	var rows: Dictionary = EVENT_CUES.get(str(e.get("t", "")), {})
	if rows.is_empty():
		return []
	var key := str(e.get(rows["by"], "")).to_lower().strip_edges() if rows.has("by") else ""
	return rows[key] if key != "by" and rows.has(key) else rows[""]


const TURN_MENDS := ["spore_regen", "eclipse_regen", "hull_regen", "damcon",
	"khepra_rider", "m3_repay", "m3_regrow"]


func _bare_mend_fac(uid: String) -> String:
	var unit: Variant = VU.get(uid)
	if uid.is_empty() or not (unit is Dictionary): return ""
	var cap: Variant = (unit as Dictionary).get("shMax")
	if not (cap is int or cap is float) or float(cap) != 0.0: return ""
	var fac: String = FactionIds.canon((unit as Dictionary).get("fac", ""))
	return fac if fac in ["chorus", "eclipse"] else ""


func _event_sfx(e: Dictionary, pos: Variant = null, gap_key := "") -> void:
	var c := event_cue(e)
	if sfx == null or c.is_empty():
		return
	var revive := str(e.get("t", "")) == "death_save" and str(e.get("kind", "")) == "reanimate"
	if str(e.get("t", "")) == "heal" or revive:
		var uid := str(e.get("unit", ""))
		var material := _bare_mend_fac(uid)
		if not material.is_empty():
			if float(_z0(e.get("hp" if revive else "amount"))) <= 0.0: return
			if revive and _batch_callout_seen.has("%s|revive" % uid): return
			var passive := not revive and str(e.get("source", "")) in TURN_MENDS
			if passive:
				if _batch_callout_seen.has("turn_mend_audio"): return
				_batch_callout_seen["turn_mend_audio"] = true
			sfx.play("hull_mend", {"variant": material, "pos": pos,
				"gain": 0.25 if passive else 0.45, "gap_key": "turn_mend" if passive else uid})
			return
	var o := {"gain": c[1], "rate": c[2]}
	if pos is Vector3:
		o["pos"] = pos
	if not gap_key.is_empty():
		o["gap_key"] = gap_key
	# Issue 4554: a blast is heard in its own faction's explosion. hit_ion's variants name the hull that was struck, so an
	# ion blast keeps the plain cue.
	var cue := str(c[0])
	var fac := str(e["faction"]) if e.get("faction") != null else ""
	if str(e.get("t", "")) in OWN_HULL_EVENTS:
		fac = str(VU.get(str(e.get("unit", "")), {}).get("fac", ""))
	if fac != "" and cue.begins_with("boom_"):
		o["variant"] = fac
	elif cue == "patter_hull" and Sfx.HIT_BY_TARGET.has(FactionIds.canon(fac)):
		cue = "hit_debris_settle"   # issue 4765: metal plates patter; glass, stone and flesh shed their own debris
		o["variant"] = fac
	sfx.play(cue, o)


func _play_hazard_sfx(e: Dictionary, uid: String, norm_hazard: String) -> void:
	if uid.is_empty() or not is_instance_valid(views.get(uid)):
		return
	var hkey := "%s|hazard_sfx|%s" % [uid, norm_hazard]
	if _batch_callout_seen.has(hkey):
		return
	_batch_callout_seen[hkey] = true
	_event_sfx(e, _pos(uid), uid)


func _play_burning_callout(e: Dictionary, batch_view := {}) -> void:
	var buid := str(e.get("unit", ""))
	if _is_unit_dead_for_callout(buid, batch_view):
		return
	var bkey := "%s|fire" % buid
	if not _batch_status_seen.has(bkey):
		_batch_status_seen[bkey] = true
		# Issue 4554: this callout is the ship's one fire beat in the batch (the status event after it is dropped as a repeat),
		# so it lights the fire too.
		if gfx != null and gfx.has_method("ship"):
			STATUS_FX.status_apply_cue(gfx, gfx.ship(buid), "burning")
		_float(buid, "Fire on deck", Color("#f08a4b"), FLOAT_LANE_SHIELD * 2.0)
		_play_hazard_sfx(e, buid, "fire")


var _mend_voiced := false   # issue 4617: the ability now playing leaves its sound to the repair that follows it


# Issue 4617: a repair ability is heard once, where the hull mends. True when event i is followed by its own repair of a ship
# in view, whose event plays that sound. With none, the ability keeps its own.
func _mend_follows(evs: Array, i: int) -> bool:
	for k in range(i + 1, evs.size()):
		var e: Dictionary = evs[k]
		if e["t"] in ["ability", "activation"]:
			return false
		if e["t"] == "heal" and str(e.get("source", "")) == str(evs[i].get("ab", "")):
			return float(_z0(e.get("amount"))) > 0.0 and is_instance_valid(views.get(str(e.get("unit", ""))))
	return false

const NOVA_ACTION_STOPS := ["ability", "activation", "blink", "blast_cancel", "command", "command_warning", "fire", "move", "order", "ram", "round", "side"]

static func _nova_hits_follow(evs: Array, i: int) -> bool:
	var ev0: Dictionary = evs[i]; var shooter := str(ev0.get("unit", ""))
	if shooter.is_empty(): return true
	for k in range(i + 1, evs.size()):
		var ev: Dictionary = evs[k]
		var kind := str(ev.get("t", ""))
		if kind in NOVA_ACTION_STOPS: return false
		if kind == "hit" and str(ev.get("unit", "")) == shooter and str(ev.get("weapon", "")) == "nova": return true
	return false

func _play_daybreak_recoil(id: String) -> void:
	if sfx == null or showcase: return
	var fx_ship: Variant = gfx.ship(id) if gfx != null and gfx.has_method("ship") else null
	var pos: Vector3 = fx_ship.to_world(fx_ship.hull.bow) if fx_ship != null and fx_ship.has_method("to_world") and "hull" in fx_ship and fx_ship.hull != null else _pos(id)
	var fac := str(VU.get(id, {}).get("fac", ""))
	if fac.is_empty(): fac = "sunward"
	sfx.play("nova_release", {"pos": pos, "gain": 1.0, "variant": fac})

func _note_blast_lock(allow_sound := true) -> void:
	var shot := _locked_blast()
	if shot.is_empty(): _blast_lock_sig = ""; return
	var c: Dictionary = shot["center"]
	var shooter := str(shot["shooter"])
	var key: String = "%s|%d,%d|%d" % [shooter, int(c["q"]), int(c["r"]), int(shot["due_round"])]
	if key == _blast_lock_sig: return
	_blast_lock_sig = key
	if allow_sound and not skip and not showcase and sfx != null:
		var fac := str(VU.get(shooter, {}).get("fac", ""))
		if fac.is_empty(): fac = "sunward"
		var opts: Dictionary = {"variant": fac}
		if is_instance_valid(views.get(shooter)): opts["pos"] = _pos(shooter)
		sfx.play("boss_lock", opts)

# story hook: every rules event reaches battle voice exactly once, including a volley's fire and its grouped hits,
# which _play_batch plays through _play_fire and never hands to _play_event (Artoo on PR 1552, issue 1551)
func _voice_event(e: Dictionary) -> void:
	# Issue 4153: the first round of a boss fight opens on the boss itself (a battle restored in round 1 opens the same way)
	if boss_fight and not showcase and sfx != null and str(e.get("t", "")) == "round" and int(e.get("round", 0)) == 1:
		sfx.play("evt_boss_arrival")
	if voice == null:
		return
	for l in voice.on_event(e):
		hud.add_log(l["text"], l["kind"])
		recording_cue.emit("voice", l["text"])


# C27 (issue 1911, Board pick Option A): one Hunter opening hail. The story voice (rival_lines.json) owns it, so its lines
# take the rules hail's place in the opening batch: "<Hunter> commands this fleet", the story hail, the admiral's reply,
# then the contact lines. The rules hail stays in B.log (the saved hashes hold) and is only kept off the screen. With no
# story hail the rules hail still shows and the voice lines follow it. False when the opening batch has no Hunter lines.
func _merge_hunter_opening(lines: Array) -> bool:
	if lines.is_empty() or batches.is_empty():
		return false
	var evs: Array = batches[0].get("events", [])
	var intro := -1
	var hail := -1
	for i in evs.size():
		var e = evs[i]
		if e is Dictionary and e.get("t") == "log":
			if e.get("hunter") == "intro" and intro < 0:
				intro = i
			elif e.get("hunter") == "hail" and hail < 0:
				hail = i
	if intro < 0 and hail < 0:
		return false
	var story_hail := lines.any(func(l): return str(l.get("moment", "")) == "hunter_hail")
	var at := intro + 1
	if hail >= 0:
		if story_hail:
			evs.remove_at(hail)
			at = hail
		else:
			at = hail + 1
	for l in lines:
		evs.insert(at, {"t": "log", "text": str(l["text"]), "kind": str(l["kind"]), "voice": true,
			"comms_hail": l.get("who") == "admiral"})
		at += 1
	return true


func _play_event(e: Dictionary, batch_view := {}, breaking_hit := false) -> void:
	var live_us := _live_cpu_start()
	var live_frame := Engine.get_process_frames() if live_us >= 0 else -1
	var gen := _gen
	_voice_event(e)
	if live_us >= 0:
		_live_cpu_end(live_us, "event.%s.dispatch" % e["t"], e.get("unit", ""))
	match e["t"]:
		"adaptation":
			if not adaptation_heard:
				adaptation_heard = true
				sfx.play("adapt_shift")
		"round":
			music_hits = 0
			cam_director.begin_round(int(e["round"]))
			_log("Round %d." % int(e["round"]), "x")
			if finale_fight and world != null and world.has_method("finale_for_round"):
				world.finale_for_round(int(e["round"]))   # R78 Q18: one more sector catches the new sun
			if not bot and not showcase:
				hud.set_phase("", "")
			fired_in_act.clear()
			if int(e["round"]) > 1 or not bot:
				sfx.turn("round")
				hud.banner("Round %d" % int(e["round"]))
				if _clock_opening: LoadClock.mark("opening_banner")
				await wait(float(PACE["banner"]) + 140.0)
				if _clock_opening and not _stale(gen): LoadClock.mark("opening_after_banner")
		"regen_unlock":
			if disp.has(e["unit"]):
				_show_regen_lock(e["unit"], false)
				regen_unlocks[e["unit"]] = int(regen_unlocks.get(e["unit"], 0)) + 1
		"log":
			hud.add_log(str(e.get("text", "")), str(e.get("kind", "")) if e.get("kind") != null else "")
			if e.get("voice", false):
				recording_cue.emit("voice", str(e.get("text", "")))   # a story opening line merged into the opening batch (C27)
			if e.get("comms_hail", false):
				_comms_hail(str(e["text"]))
		"float":
			# rules.gd flt(): the boon and lineage callout over a ship (issue #305)
			var dyv = e.get("dy")
			_rules_float(e.get("unit"), str(e.get("text", "")), str(e.get("color", "#d0a64b")), float(dyv) if dyv != null else 0.0)
		"wing":
			# a squadron appears beside its carrier: draw it now (the view after the batch fills in the rest)
			if not views.has(e["unit"]):
				var par: Dictionary = VU.get(e.get("parent"), {})
				var wu := {"id": e["unit"], "side": par.get("side", "enemy"), "fac": par.get("fac", "meridian"), "cls": "Squadron", "tpl": str(e.get("kind", "fighter")),
					"q": int(e["q"]), "r": int(e["r"]), "facing": int(par.get("facing", 0)), "hp": 1, "maxHp": 1, "sh": [0, 0, 0, 0], "shMax": 0, "size": 0.2, "squadron": true, "flagship": false, "name": ""}
				_make_view(wu)
				var wing_hex: Vector3 = board.hex_world(int(e["q"]), int(e["r"]))
				if gfx != null and gfx.has_method("launch") and e.get("parent") != null:
					_launch_wing(str(e["parent"]), str(e["unit"]), wing_hex)
				else:
					_flash(board.hex_world(int(e["q"]), int(e["r"]), 2.0), 10.0, Color(1, 0.8, 0.5), 0.4)
					sfx.play("launch", {"pos": wing_hex, "variant": str(par.get("fac", ""))})
				_live_cpu_end(live_us, "wing.launch", e["unit"])
			await wait(220.0)
		"risen":
			_reassemble(e, batch_view)
			var ruid := str(e.get("unit", ""))
			_batch_dead.erase(ruid)
			var rkey := "%s|revive" % ruid
			if not ruid.is_empty() and not _batch_callout_seen.has(rkey):
				_batch_callout_seen[rkey] = true
				_float(e["unit"], "Risen", Color("#ddc4ff"), -30)   # only Eclipse ships rise (legionCan); Eclipse violet, never green (issue 1641)
			await wait(600.0)
		"stance":
			_float(e["unit"], "Wings: %s" % str(e["stance"]), Color("#9fd4ff"), -24)
		"blink":
			var id := str(e["unit"])
			var sv: ShipView = views.get(id)
			if sv != null:
				var dst: Vector3 = board.hex_world(int(e["to"]["q"]), int(e["to"]["r"]))
				sfx.play("phase", {"pos": sv.visual_position()})
				var transfer := func blink_snap() -> void:
					if not _stale(gen) and is_instance_valid(sv):
						sv.position = dst
						_set_rest_band(VU.get(id, {}), sv)
				var at: float = gfx.fold(id, speed, transfer) if gfx != null else -1.0
				if at >= 0.0:
					await _await_fx(at)
				else:
					var c := FLOOK.engine(str(VU.get(id, {}).get("fac", "glasswrights")))
					_flash(sv.visual_position() + Vector3(0, 2, 0), 18.0, c, 0.5)
					await wait(250.0)
					if _stale(gen):
						return
					if is_instance_valid(sv):
						sv.position = dst
						_set_rest_band(VU.get(id, {}), sv)
						_flash(sv.visual_position() + Vector3(0, 2, 0), 18.0, c, 0.5)
					await wait(250.0)
		"side":
			if e["side"] == "player":
				hud.set_chip("")
				hud.set_phase("player", "")
			elif not bot and not showcase:
				var cur_r := int(V.get("round", -1))
				if cur_r >= 0:
					cam_director.begin_round(cur_r)
				sfx.turn("enemy")
				_enemy_phase("")
		"activation":
			_acting = str(e["unit"]) if e["side"] == "enemy" else ""
			fired_in_act.erase(e["unit"])
			cam_director.begin_activation(str(e["unit"]), str(e.get("side", "")))
			if e["side"] == "enemy":
				if not bot and not showcase:
					_enemy_phase(str(e["unit"]))
				if views.has(e["unit"]):
					for sv in views.values():
						sv.set_selected(false)
					views[e["unit"]].set_selected(not _cinematic_mode, Board.LS.col("select_enemy"))
					_sync_target_silhouette()
					_follow_enemy_activation(e["unit"])
				await wait(float(PACE["aiGap"]))
		"move":
			await _play_move(e["unit"], e["path"], false)
		"undo":
			# issue 1450: the ship's last move or turn was taken back; it stands at once on the hex and facing the rules give
			# (no burn back along the path), and the reach overlay is rebuilt from there on the next refresh
			if views.has(e["unit"]) and not views[e["unit"]].dead:
				views[e["unit"]].snap_to(board.hex_world(int(e["q"]), int(e["r"])), ShipView.yaw_of(int(e["f"])))
				_set_rest_band(VU.get(e["unit"], {}), views[e["unit"]])
			reach_map.clear()
		"pulled":
			await _play_move(e["unit"], [{"q": e["to"]["q"], "r": e["to"]["r"], "f": VU[e["unit"]]["facing"] if VU.has(e["unit"]) else 0}], false)
			if _stale(gen):
				return
			_float(e["unit"], "Pulled in", Color("#c79bff"))
		"hit":
			_apply_hit(e)
			music_hits += 1
			if e.get("target") != null:
				_standalone_hit_impact(e, breaking_hit)
				if e.get("float", true):   # issue 1481: counter-fire, ram shockwave and reactor hits already float their boon number
					var h_sh := float(e["shield"]) if e.get("shield") != null else 0.0
					var h_hl := float(e["hull"]) if e.get("hull") != null else 0.0
					_float_hit(e["target"], h_sh, h_hl, _jt(e.get("crit")))
			await wait(160.0)
		"heal":
			var uid := str(e.get("unit", ""))
			var amt := float(e["amount"]) if e.get("amount") != null else 0.0
			var src := str(e.get("source", ""))
			var fac := str(VU.get(uid, {}).get("fac", ""))
			if disp.has(uid):
				var new_hp := float(e["hp"]) if e.get("hp") != null else minf(float(VU.get(uid, {}).get("maxHp", 9999.0)), float(disp[uid].get("hp", 0.0)) + amt)
				disp[uid]["hp"] = new_hp
				_sync_critical_hull(uid)
				if is_instance_valid(hud) and hud is HUD:
					hud.update_enemy_turn_hull(uid, new_hp, float(disp[uid].get("shp", 0.0)))
			if gfx != null and gfx.has_method("ship"):
				STATUS_FX.hull_regen_pulse(gfx, gfx.ship(uid), fac, amt)
			if amt > 0.0 and is_instance_valid(views.get(uid)):
				_event_sfx(e, _pos(uid))
			if amt > 0.0 and not uid.is_empty():
				var heal_col := Color("#ddc4ff") if fac == "eclipse" else Color("#8ff0a0")
				_float(uid, _heal_label(src, amt), heal_col, -24.0)
			await wait(100.0)
		"shield_regen":
			var uid := str(e.get("unit", ""))
			var amt := float(e["amount"]) if e.get("amount") != null else 0.0
			var fac := str(VU.get(uid, {}).get("fac", ""))
			var prev_shp := float(disp[uid].get("shp", 0.0)) if disp.has(uid) else 0.0
			var new_shp := float(e["shp"]) if e.get("shp") != null else (prev_shp + amt)
			if disp.has(uid):
				disp[uid]["shp"] = new_shp
				if is_instance_valid(hud) and hud is HUD:
					hud.update_enemy_turn_hull(uid, float(disp[uid].get("hp", 0.0)), new_shp)
			if gfx != null and gfx.has_method("ship"):
				STATUS_FX.shield_regen_pulse(gfx, gfx.ship(uid), fac)
			# Issue 2366: play shd_raise at low gain only on shield comeback/restore from empty.
			if prev_shp < 1.0 and new_shp >= 1.0 and is_instance_valid(views.get(uid)):
				_event_sfx(e, _pos(uid))
		"status_apply":
			var uid := str(e.get("unit", ""))
			var sk := str(e.get("kind", "")).to_lower().strip_edges()
			if sk.is_empty() or _is_unit_dead_for_callout(uid, batch_view):
				return
			var norm_sk := "fire" if sk in ["fire", "burning"] else sk
			var skey := "%s|%s" % [uid, norm_sk]
			if _batch_status_seen.has(skey):
				return
			_batch_status_seen[skey] = true
			if gfx != null and gfx.has_method("ship"):
				STATUS_FX.status_apply_cue(gfx, gfx.ship(uid), sk)
			if is_instance_valid(views.get(uid)):
				_event_sfx(e, _pos(uid))
			var tag_info := _status_tag(sk)
			if not tag_info.is_empty() and not uid.is_empty():
				_float(uid, str(tag_info[0]), tag_info[1] as Color, FLOAT_LANE_SHIELD * 2.0)
		"aoe_blast":
			var kind := str(e.get("kind", "e_spread"))
			var fac := str(e.get("faction", ""))
			var origin_p := _aoe_origin_world(e)
			var raw_targets: Variant = e.get("targets", [])
			var target_list: Array = raw_targets if raw_targets is Array else []
			var target_pts: Array = []
			for item in target_list:
				if item is Dictionary:
					var tid := str(item.get("unit", ""))
					if not tid.is_empty() and is_instance_valid(views.get(tid)):
						target_pts.append(_blast_seat(tid, origin_p))
						if kind == "ionpulse" and disp.has(tid):
							var drained := float(item["shield"]) if item.get("shield") != null else 0.0
							if drained > 0.0:
								disp[tid]["shp"] = maxf(0.0, float(disp[tid].get("shp", 0.0)) - drained)
								if is_instance_valid(hud) and hud is HUD:
									hud.update_enemy_turn_hull(tid, float(disp[tid].get("hp", 0.0)), float(disp[tid].get("shp", 0.0)))
				elif item is Vector3:
					target_pts.append(item)
			if gfx != null and gfx.has_method("faction_info"):
				WEAPON_FX.aoe_blast(gfx, origin_p, target_pts, kind, fac)
			elif origin_p.is_finite():
				_flash(origin_p, 24.0, FLOOK.weapon(fac if not fac.is_empty() else "sunward"), 0.45)
			if origin_p.is_finite():
				_event_sfx(e, origin_p)
			await wait(140.0)
		"reflect":
			var uid := str(e.get("unit", ""))
			var from_id := str(e.get("from", ""))
			var rkind := str(e.get("kind", "mirror"))
			var hull_dmg := float(e["hull"]) if e.get("hull") != null else 0.0
			if disp.has(uid):
				var new_hp := float(e["hp"]) if e.get("hp") != null else maxf(0.0, float(disp[uid].get("hp", 0.0)) - hull_dmg)
				disp[uid]["hp"] = new_hp
				_sync_critical_hull(uid)
				if is_instance_valid(hud) and hud is HUD:
					hud.update_enemy_turn_hull(uid, new_hp, float(disp[uid].get("shp", 0.0)))
			# issue 4212: Brace counter-fire also sends its own quiet hit (rules.gd _quietHit), which already drew and
			# sounded the impact; only the mirror reflection plays one here
			var replayed := rkind == "riposte"
			if not replayed and gfx != null and gfx.has_method("standalone_hit") and is_instance_valid(views.get(uid)):
				var from_p := _pos(from_id) if is_instance_valid(views.get(from_id)) else Vector3.INF
				gfx.standalone_hit(uid, {"target": uid, "unit": from_id, "hull": hull_dmg, "shield": 0.0,
					"crit": false, "armorFraction": 0.0, "shieldFraction": -1.0,
					"weapon": rkind, "fx_look": "prism" if rkind == "mirror" else "macro",
					"faction": str(VU.get(from_id, {}).get("fac", VU.get(uid, {}).get("fac", "sunward")))}, from_p, false)
			if not replayed and sfx != null and is_instance_valid(views.get(uid)):
				sfx.impact("shell", str(VU.get(uid, {}).get("fac", "")), _pos(uid), WeaponWeight.Severity.SOLID, _at_fx, "", rkind, false)
			if not uid.is_empty():
				var rkey := "%s|reflect|%d" % [uid, roundi(hull_dmg)]
				if not _batch_callout_seen.has(rkey):
					_batch_callout_seen[rkey] = true
					var rtxt := ("Reflected! −%d" % int(round(hull_dmg))) if hull_dmg > 0.0 else "Reflected!"
					_float(uid, rtxt, Color("#ffe0a8"), -24.0)
			await wait(100.0)
		"self_burn":
			var uid := str(e.get("unit", ""))
			var src := str(e.get("source", "coolant"))
			var hull_dmg := float(e["hull"]) if e.get("hull") != null else 0.0
			if disp.has(uid):
				var new_hp := float(e["hp"]) if e.get("hp") != null else maxf(0.0, float(disp[uid].get("hp", 0.0)) - hull_dmg)
				disp[uid]["hp"] = new_hp
				_sync_critical_hull(uid)
				if is_instance_valid(hud) and hud is HUD:
					hud.update_enemy_turn_hull(uid, new_hp, float(disp[uid].get("shp", 0.0)))
			if gfx != null and gfx.has_method("ship"):
				STATUS_FX.status_apply_cue(gfx, gfx.ship(uid), "acid" if src == "burn_stays" else "burning")
			if is_instance_valid(views.get(uid)):
				_event_sfx(e, _pos(uid))
			if not uid.is_empty():
				var sbkey := "%s|self_burn|%s|%d" % [uid, src, roundi(hull_dmg)]
				if not _batch_callout_seen.has(sbkey):
					_batch_callout_seen[sbkey] = true
					var lbl := ("Acid −%d" % int(round(hull_dmg))) if src == "burn_stays" else ("Coolant −%d" % int(round(hull_dmg)))
					_float(uid, lbl, Color("#c8e04a") if src == "burn_stays" else Color("#ff7a6e"), -28.0)
			await wait(100.0)
		"death_save":
			var uid := str(e.get("unit", ""))
			var dkind := str(e.get("kind", "last_stand"))
			var fac := str(VU.get(uid, {}).get("fac", ""))
			if disp.has(uid) and e.get("hp") != null:
				var new_hp := float(e["hp"])
				disp[uid]["hp"] = new_hp
				_sync_critical_hull(uid)
				if is_instance_valid(hud) and hud is HUD:
					hud.update_enemy_turn_hull(uid, new_hp, float(disp[uid].get("shp", 0.0)))
			if gfx != null and gfx.has_method("ship"):
				if dkind == "fold_miss":
					STATUS_FX.status_apply_cue(gfx, gfx.ship(uid), "fold")
				else:
					STATUS_FX.hull_regen_pulse(gfx, gfx.ship(uid), fac, maxf(float(e["hp"]) if e.get("hp") != null else 1.0, 1.0))
			if is_instance_valid(views.get(uid)):
				_event_sfx(e, _pos(uid))
			if not uid.is_empty():
				var dcat := "revive" if dkind == "reanimate" else "death_save"
				var dkey := "%s|%s" % [uid, dcat]
				if not _batch_callout_seen.has(dkey):
					_batch_callout_seen[dkey] = true
					var ds_text := "Last stand!"
					var ds_col := Color("#ffd27a")
					match dkind:
						"phylactery":
							ds_text = "Last stand!"
							ds_col = Color("#8ff0a0")
						"reanimate":
							ds_text = "Reassembling!"
							ds_col = Color("#ddc4ff")
						"fold_miss":
							ds_text = "Folded!"
							ds_col = Color("#c79bff")
					_float(uid, ds_text, ds_col, -30.0)
			await wait(140.0)
		"shield_down":
			_display_shields_down(str(e["unit"]))
			_float(e["unit"], "Shields down", Color("#9fe2ff"), -40)
			sfx.shield(_pos(e["unit"]), true, str(VU.get(e["unit"], {}).get("fac", "")), 0.0, -1.0, _unit_fx_band(VU.get(e["unit"], {})))
			# issue 1239 (F2.5): a shield that drops with no volley to carry it (a storm, a special) still plays its failure
			if gfx != null and gfx.has_method("shield_break"):
				gfx.shield_break(str(e["unit"]), int(e["quad"]),
					gfx.take_break_hit(str(e["unit"])) if gfx.has_method("take_break_hit") else Vector3.INF)
		"section_down":
			_comms_section_losses([e])
			var sec := str(e["section"])
			_plate_section_down(str(e["unit"]), sec)
			_log("%s: %s destroyed. %s" % [_name(e["unit"]), SEC_NAME.get(sec, sec), "Forward weapons silenced." if sec == "prow" else "Flank guns and shield generator gone." if sec == "mid" else "Engines crippled."], "e" if _side(e["unit"]) == "player" else "p")
		"system":
			_log("%s: %s." % [_name(e["unit"]), str(e["text"])], "e" if _side(e["unit"]) == "player" else "p")
		"burning":
			_play_burning_callout(e, batch_view)
		"tick":
			var tuid := str(e.get("unit", ""))
			var tkind := str(e.get("kind", "")).to_lower().strip_edges()
			var norm_tk := "fire" if tkind in ["fire", "burning"] else tkind
			var hull := float(e.get("hull", 0.0))
			var d: Dictionary = disp.get(tuid, {})
			if d.has("hp"):
				d["hp"] = float(d["hp"]) - hull
				_sync_critical_hull(tuid)
			var lbl := {"fire": ["Fire", "#f08a4b"], "acid": ["Acid", "#c8e04a"], "tidal": ["Tidal stress", "#c79bff"], "storm": ["Ion storm", "#9fd4ff"]}.get(norm_tk, ["", "#ffffff"])
			_float(tuid, "%s −%d" % [lbl[0], int(hull)] if hull > 0.0 else str(lbl[0]), Color(lbl[1]))
			if norm_tk == "storm" and views.has(tuid):
				_emit_storm_drain(tuid, batch_view)
			if gfx != null and gfx.has_method("tick"):
				gfx.tick(tuid, norm_tk)
			_play_hazard_sfx(e, tuid, norm_tk)
			await wait(120.0)
		"ability":
			var ab := str(e["ab"])
			var id := str(e["unit"])
			var A = TBL.get("ABILITIES", {}).get(ab, {})
			if ab != "launch":
				_log("%s: %s." % [_name(id), str(A.get("n", ab))], _who(id))
			if ab == "blink":
				# Rules emit the authoritative blink event next, for player and AI alike.
				return
			if ab == "phase":
				sfx.play("phase", {"pos": _pos(id)})
				var at: float = gfx.fold(id, speed) if gfx != null else -1.0
				if at >= 0.0:
					await _await_fx(at)
					return
				_flash(_pos(id) + Vector3(0, 2, 0), 22.0, Color("#ddc4ff"), 0.9)
			elif ab == "nova" and e.get("hex") != null:
				var nova_u: Dictionary = VU.get(id, {})
				var nova_fac := str(nova_u.get("fac", ""))
				var canon_fac := FactionIds.canon(nova_fac)
				var boss_nova_fac: bool = canon_fac in ["sunward", "meridian", "eclipse"]
				var marked_shot: bool = not id.is_empty() and str(_locked_blast().get("shooter", "")) == id and boss_nova_fac
				var boss_nova: bool = marked_shot or (boss_nova_fac and (bool(nova_u.get("boss", false)) or bool(nova_u.get("flagship", false)) or str(nova_u.get("tpl", "")) in ["ascendant", "h_boss", "d_boss"]))
				var empty_dodge: bool = marked_shot and _nova_empty
				_nova_empty = false
				var audio_gen := _audio_gen
				var p: Vector3 = _nova_point(int(e["hex"]["q"]), int(e["hex"]["r"]))
				speed = _action_speed(nova_u, "nova", speed, skip)
				var fx_now0: float = float(gfx.now) if gfx != null else -1.0
				var at: float = gfx.nova(id, p, speed) if gfx != null else -1.0
				var nova_pace: float = maxf(speed, 0.01)
				var fire_at: float = at - SPECIAL_FX.NOVA_FLIGHT * nova_pace
				if sfx != null:
					var charge_opts: Dictionary = {"pos": _pos(id)}
					if boss_nova:
						charge_opts["variant"] = nova_fac
						if at >= 0.0 and not skip and fire_at - fx_now0 >= 0.06:
							charge_opts["duration"] = fire_at - fx_now0
						sfx.play("boss_charge", charge_opts)
					else:
						sfx.play("charge", charge_opts)
				if at >= 0.0:
					if boss_nova:
						_at_fx(maxf(fire_at - float(gfx.now), 0.0), _play_daybreak_recoil.bind(id))
					if not await _await_fx(at):
						return
				else:
					_flash(_pos(id) + Vector3(0, 2, 0), 18.0, Color(1, 0.8, 0.5), 0.5)
					if boss_nova:
						await wait(SPECIAL_FX.NOVA_CHARGE * 1000.0)
						if _stale(gen): return
						if audio_gen == _audio_gen: _play_daybreak_recoil(id)
						await wait(SPECIAL_FX.NOVA_FLIGHT * 1000.0)
					else:
						await wait(850.0)
					if _stale(gen):
						return
					_flash(p, 60.0, Color(1, 0.7, 0.4), 0.8)
				if sfx != null and audio_gen == _audio_gen:
					if empty_dodge:
						sfx.play("boom_s", {"pos": p, "gain": 0.85, "variant": nova_fac})
					else:
						sfx.play("boom_l", {"pos": p, "gain": 0.9, "variant": nova_fac})
						sfx.play("bass_drop", {"pos": p, "gain": 0.75, "variant": nova_fac})
				if V.get("locked_blast", {}).get("shooter") == id:
					_retire_blast()
			else:
				# Launch has its own event when the wing actually leaves the carrier.
				if sfx != null:
					match ab:
						"regrow", "reclaim", "repair":
							if not _mend_voiced and _bare_mend_fac(id).is_empty():
								sfx.play("shd_raise", {"pos": _pos(id), "gain": 0.7, "rate": 0.85})
						"reload", "rearm":
							sfx.play("brace_lock", {"pos": _pos(id), "gain": 0.65, "rate": 1.12})
						"surge":
							if not _ability_recovers_shield(id, batch_view):
								sfx.play("charge", {"pos": _pos(id), "gain": 0.55})
						"focus", "overburn", "frenzy", "ionpulse", "evasive":
							sfx.play("charge", {"pos": _pos(id), "gain": 0.55})
				if gfx != null:
					gfx.ability(id, ab)
				else:
					_flash(_pos(id) + Vector3(0, 2, 0), 18.0, FLOOK.engine(str(VU.get(id, {}).get("fac", "meridian"))), 0.5)
			await wait(60.0 if ab == "nova" else 300.0)   # issue 4765: the shell has already flown, so its hits follow at once
		"order":
			var O = TBL.get("ORDERS", {}).get(str(e["order"]), {})
			_log("%s: %s." % [_name(e["unit"]), str(O.get("n", e["order"]))], _who(e["unit"]))
			if e["order"] == "brace":
				sfx.play("brace_lock", {"pos": _pos(e["unit"])})
				_rules_float(e["unit"], "Braced", "#9fd4ff", -24)
			await wait(200.0)
		"ram":
			await _play_move(e["unit"], e["path"], true, str(e["target"]))
			if _stale(gen):
				return
			var charging: ShipView = views.get(e["unit"])
			if is_instance_valid(charging):
				charging.ram_hit()
			var struck: Dictionary = VU.get(e["target"], {})
			var struck_hull := float(_z0(struck.get("maxHp")))
			sfx.ram(_pos(e["target"]), _unit_fx_band(struck), float(_z0(e.get("dmg"))) / struck_hull if struck_hull > 0.0 else 0.0)
			# issue 1524 (fx/API.md 11): the approved ram look: the crumple on the target's struck section, a smaller one on
			# the rammer's bow, the biggest shove and the zoom punch. The generic pop stays only when the fx layer drew nothing.
			var rammed := false
			if gfx != null and gfx.has_method("volley"):
				var target_id := str(e["target"])
				var rammer_id := str(e["unit"])
				var target_fx = gfx.ship(target_id) if dying.has(target_id) and gfx.has_method("ship") else null
				var hull_inverse: Transform3D = target_fx.xf().affine_inverse() if target_fx != null else Transform3D.IDENTITY
				var rr: Dictionary = gfx.volley(str(e["unit"]), "torp", str(e["target"]), {"weapon_id": "ram", "shots": [true],
					"hits": [{"shield": float(_z0(e.get("soak"))), "hull": int(e["dmg"]), "section": str(e["section"]), "crit": false,
						"fatal": _fatal_hit_stamps.has(e.get("hit_stamp"))}]})   # issue 2436 (Artoo on PR 2461): a killing ram is the KILL tier
				rammed = not (rr.get("impacts", []) as Array).is_empty()
				if rammed:
					var points: Array = rr.get("points", [])
					if target_fx != null and not points.is_empty():
						_remember_death_hit({"unit": rammer_id, "target": target_id, "hull": e["dmg"],
							"hit_stamp": e.get("hit_stamp")}, "", hull_inverse * points[0])
					var rammer_fx = gfx.ship(rammer_id) if dying.has(rammer_id) and gfx.has_method("ship") else null
					if rammer_fx != null:
						_remember_death_hit({"unit": target_id, "target": rammer_id, "hull": e["recoil"],
							"hit_stamp": e.get("recoil_stamp")}, "", rammer_fx.hull.bow)
			if not rammed:
				_flash(_pos(e["target"]) + Vector3(0, 2, 0), 30.0, Color(1, 0.7, 0.4), 0.6)
			_log("%s rams %s at full speed: %d to its %s, %d back to the ram." % [_name(e["unit"]), _name(e["target"]), int(e["dmg"]), SEC_NAME.get(str(e["section"]), str(e["section"])), int(e["recoil"])], _who(e["unit"]))
			var d: Dictionary = disp.get(e["target"], {})
			if d.has("hp"):
				d["hp"] = float(d["hp"]) - float(e["dmg"])
				_sync_critical_hull(e["target"])
			if e.get("sh") is Array and d.has("sh"):
				d["sh"] = (e["sh"] as Array).duplicate()   # issue 1481: the ram's soak shows on the shield readout too
			# issue 4212: the shield pool the ram's soak spent (rules.gd ramUnit _spend_shield) comes off the readout too
			if e.get("soak") != null and float(e["soak"]) > 0.0 and d.has("shp"):
				d["shp"] = maxf(0.0, float(d["shp"]) - float(e["soak"]))
			if d.has("hp") and is_instance_valid(hud) and hud is HUD:
				hud.update_enemy_turn_hull(str(e["target"]), float(d["hp"]), float(d.get("shp", 0.0)))
			var d2: Dictionary = disp.get(e["unit"], {})
			if d2.has("hp"):
				d2["hp"] = float(d2["hp"]) - float(e["recoil"])
				_sync_critical_hull(e["unit"])
			# issue 4765: a ram that kills either ship goes straight to the death, which has its own hold
			await wait(80.0 if dying.has(str(e["target"])) or dying.has(str(e["unit"])) else 500.0)
			if not _stale(gen) and float(d.get("hp", 1)) > 0.0 and float(d2.get("hp", 1)) > 0.0:
				var rammer: ShipView = views.get(e["unit"])
				if is_instance_valid(rammer) and not rammer.dead:
					# Contact is deliberate. Only separate the two resting hulls after impact.
					var old_band := rammer.band_y
					_set_rest_band(VU.get(e["unit"], {}), rammer)
					if not reduce_motion:
						rammer.elev += old_band - rammer.band_y
		"blast_cancel":
			_retire_blast()
		"command_warning":
			var warn_lock: bool = batch_view.get("locked_blast") is Dictionary and not (batch_view["locked_blast"] as Dictionary).is_empty()
			if warn_lock:
				V["locked_blast"] = batch_view["locked_blast"]
				_overlay()
			var C = _command(str(e["id"]), _event_unit(e))
			_log("%s is preparing %s. It strikes next round." % [_name(e["unit"]), str(C.get("n", e["id"]))], "e")
			hud.set_watch(_watch_info(true))   # issue 4799: the pill comes with the sound and stays until the Command strikes
			hud.set_plan(_plan_info(true))
			_event_sfx(e)
			if warn_lock: _note_blast_lock(not skip)
			await wait(float(PACE["banner"]) + 140.0)
		"command":
			var C = _command(str(e["id"]), _event_unit(e))
			var command_name := str(C.get("n", e["id"]))
			var shown := false
			_event_sfx(e)
			if e["side"] == "player":
				shown = _send_comms(CommsKind.COMMAND, _admiral_comms(), "%s is active." % command_name)
			_log("%s: %s!" % [_name(e["unit"]), command_name], "e" if e["side"] == "enemy" else "p")
			if not shown:
				hud.banner(command_name, Color("#ff8a6a") if e["side"] == "enemy" else Color("#ff8a3a"))
			# issue 1524 (fx/API.md 11): the flagship's command pulse under the banner
			# (the player's command names no unit: it pulses that side's living flagship)
			var cmd_ship := _command_ship(e)
			if cmd_ship != "" and gfx != null and gfx.has_method("command"):
				gfx.command(cmd_ship, str(e["id"]))
			await wait(float(PACE["banner"]) + 140.0)
		"wreck":
			# Issue 1236: the wreck sits in the footprint it blocks. Its death pieces are kept near it from the start;
			# the board marks the hex once the death has played ("death" below).
			wrecked[e["unit"]] = Vector2i(int(e["q"]), int(e["r"]))
			if e.get("bow") is Dictionary:
				wreck_bows[e["unit"]] = Vector2i(int(e["bow"].q), int(e["bow"].r))
			if gfx != null and gfx.has_method("anchor_wreck"):
				var stern: Vector3 = board.hex_world(int(e["q"]), int(e["r"]))
				var bow: Vector2i = wreck_bows.get(e["unit"], wrecked[e["unit"]])
				var center := stern.lerp(board.hex_world(bow.x, bow.y), 0.5)
				gfx.anchor_wreck(str(e["unit"]), center, board.HS * WRECK_LEASH_K + stern.distance_to(center))
			_log(TERRAIN_WORDS.wreck_line(TBL, _name(e["unit"])), "x")   # issue 2464: the table's words (the rules log shows the same)
		"death":
			_comms_kill(e, batch_view)
			await _play_death(e, batch_view)
			if _stale(gen):
				return
			if wrecked.has(e["unit"]):
				_lay_wreck(e["unit"])
		"fled":
			var id := str(e["unit"])
			var sv: ShipView = views.get(id)
			if is_instance_valid(sv):
				_event_sfx(e, sv.visual_position())
			var at: float = gfx.jump_out(id, speed) if gfx != null else -1.0
			if sv != null:
				if at >= 0.0:
					sv.dead = true
					if sv.marker != null:
						sv.marker.visible = false
					sv.ring.visible = false
					sv.set_critical_hull(false)
				else:
					sv.flee()
					# The fallback flies longer than the event hold. Park it when it hides, not when the hold ends.
					var park := _park_dead_view.bind(sv)
					if not sv.visible:
						_park_dead_view(sv)
					elif not sv.visibility_changed.is_connected(park):
						sv.visibility_changed.connect(park, CONNECT_ONE_SHOT)
				_retire_dead_plate(id, sv)
			_log("%s leaves the battle." % _name(id), "e" if _side(id) == "player" else "s")
			if at >= 0.0:
				if await _await_fx(at) and is_instance_valid(sv) and views.get(id) == sv and sv.dead:
					_park_dead_view(sv)
			else:
				await wait(300.0)
		"end":
			pass
		"turn_blocked":
			pass  # The following float event already tells the player why the bow could not swing.
		_:
			# Issue 359: an event kind with no branch above is logged once per kind instead of being dropped silently, so a
			# new rules event the screen does not draw shows up in the log and fails GitHub's bot battle check.
			# hunter_signature is read by the story voice above and draws nothing here, so it is not reported.
			var kind := str(e["t"])
			var seen: Dictionary = get_meta("unknown_events", {})
			if kind != "hunter_signature" and not seen.has(kind):
				seen[kind] = true
				set_meta("unknown_events", seen)
				push_warning("battle: unknown event kind \"%s\" (no branch in battle.gd _play_event)" % kind)
	# If the event awaited another frame, only its explicitly timed work is CPU evidence.
	if live_frame >= 0 and Engine.get_process_frames() == live_frame:
		_live_cpu_end(live_us, "event.%s" % e["t"], e.get("unit", ""))


const WRECK_LEASH_K := 0.8      # issue 1236: a blocking wreck's pieces rest within this share of the hex radius
const WRECK_CHECK_S := 4.0      # effect seconds before the board checks a new wreck for missing pieces


# Round restore plays round/side events, not past deaths. The snapshot still owns the dead unit and its blocked cells.
func _saved_wreck_footprints(view: Dictionary) -> Dictionary:
	var wrecks := {}
	var terrain: Dictionary = view.get("terrain", {})
	for u: Dictionary in view.get("units", []):
		if not u["dead"] or u["squadron"]:
			continue
		var id: String = u["id"]
		var dead: Dictionary = api.unit(id)
		if not dead.get("hulk", false):
			continue   # an ordinary map hulk is not this ship's wreck
		var feet: Array[Vector2i] = []
		for h: Dictionary in u["foot"]:
			if terrain.get(board.key(h.q, h.r)) == "hulk":
				feet.append(Vector2i(h.q, h.r))
		if not feet.is_empty():
			wrecks[id] = feet
	return wrecks


# issue 1236: the board marks a wreck's hex, and lays the burnt hulk there if the death left nothing to see
func _lay_wreck(unit) -> void:
	var at: Vector2i = wrecked[unit]
	var bow: Vector2i = wreck_bows.get(unit, at)
	var id := str(unit)
	var effects = gfx
	var first: bool = not board.wrecks.has(id)
	# the dead ship's own faction from its live view (the board's build-time view misses reinforcements: Artoo on PR 1772)
	var u = VU.get(unit)
	var sv = views.get(unit)
	var fac: String = str(u["fac"]) if u is Dictionary and u.get("fac") != null else (str(sv.fac) if sv != null and is_instance_valid(sv) else "")
	if bow != at:
		board.add_wreck_pair(id, at, bow, fac)
	else:
		board.add_wreck(id, at.x, at.y, false, fac)
	if not is_instance_valid(effects) or not effects.has_method("wreck_settled"):
		return   # no effects: the ship view keeps its own darkened hull in place (ShipView.die)
	var built: int = board.built
	var ship = effects.ship(id)
	# A recheck of an established wreck can run immediately if its death has already settled.
	var check_at: float = float(effects.now) + (WRECK_CHECK_S if first or not effects.wreck_settled(id) else 0.0)
	if not await _await_fx(check_at, effects.wreck_settled.bind(id)):
		return
	if not is_instance_valid(board) or board.built != built or not wrecked.has(unit) or wrecked[unit] != at:
		return
	if board.wrecks.get(id, "") == board.key(at.x, at.y) and effects.ship(id) == ship and int(effects.wreck_pieces(id)) == 0:
		var started := Time.get_ticks_usec()
		board.add_wreck(id, at.x, at.y, true, fac)
		if bow != at:
			board.add_wreck(id + ":bow", bow.x, bow.y, true, fac)
		if effects.has_method("pend"):
			effects.pend("split:board_hulk", started)


func _reassemble(e: Dictionary, batch_view: Dictionary) -> void:
	var id: String = str(e["unit"])
	var sv: ShipView = views.get(id)
	if sv == null:
		return
	# Use the batch view for ship identity, not for damage that has yet to play.
	var prior: Dictionary = VU.get(id, {})
	var ru := prior
	for unit in batch_view.get("units", []):
		if unit["id"] == id:
			ru = unit
			break
	if gfx != null and gfx.has_method("remove_ship"):
		gfx.clear_wreck(id)
		gfx.remove_ship(id)
	wrecked.erase(id)
	wreck_bows.erase(id)
	sv.remove_meta("plate_off")
	sv.revive()
	if sv.has_meta("death_view_parked"):
		sv.remove_meta("death_view_parked")
		sv.set_process(true)
	var yaw := ShipView.yaw_of(ru["facing"]) if ru.has("facing") else sv.cur_yaw
	sv.snap_to(board.hex_world(int(e["q"]), int(e["r"])), yaw)
	if not ru.is_empty():
		_register_fx_ship(ru, sv)
		# The rise restores hull and sections and clears fire. It leaves shields as they were;
		# the rest of the turn (including any tidal tick) has not happened in playback yet.
		var frac := float(TBL["LEGION_HP"])
		var hp := maxf(1.0, JSM.jsround(float(ru["maxHp"]) * frac))
		var d: Dictionary = disp.get(id, _display_snapshot(prior if not prior.is_empty() else ru)).duplicate()
		d["hp"] = hp
		disp[id] = d
		_disp_gen += 1
		_sync_critical_hull(id, ru)
		var sec := {}
		if ru.get("sec") is Dictionary:
			for key in ru["sec"]:
				var cap := float(ru["sec"][key]["max"])
				sec[key] = {"hp": maxf(1.0, JSM.jsround(cap * frac)), "max": cap, "broken": false}
		if _plate_state.has(id):
			var risen := ru.duplicate()
			risen["sec"] = sec if not sec.is_empty() else null
			_plate_state[id]["sections"] = ShipSections.read(risen)
			_plate_state[id]["generator_lost"] = false
		if gfx != null and gfx.has_method("sync_ship"):
			gfx.sync_ship(id, {"hp": hp, "maxHp": ru["maxHp"], "sec": sec, "sh": d["sh"], "burning": false})
	# Eclipse returns with a low fold followed by the fleet arrival swell.
	var pos := sv.visual_position()
	if sfx != null:
		sfx.play("phase", {"pos": pos, "rate": 0.75})
		sfx.play("arrive_jump", {"pos": pos, "delay": 0.18, "gain": 0.85})
	if gfx == null or gfx.rift_in(id, speed, 0.0, true) < 0.0:
		_flash(sv.visual_position() + Vector3(0, 2, 0), 16.0, FLOOK.engine(str(ru.get("fac", "eclipse"))), 0.8)


# the battle log: the rules' own log lines (G1 log events, word for word as the game); the scene's own lines are kept
# only as a fallback for a rules build without log events
var rules_log := true


func _log(m: String, c: String) -> void:
	if not rules_log:
		hud.add_log(m, c)


# The unit an event names, or "" when it names none (a player command carries a null unit).
func _event_unit(e: Dictionary) -> String:
	return str(e["unit"]) if e.get("unit") != null else ""


# What each faction's boss Command will do, in one sentence. The rules word it for the round it strikes, so "now" and "this
# round" come out, and every ship is named as the enemy's or yours. A warning can play while a worker owns the rules, so
# setup reads the lines before any worker starts (issue 4093). They never change.
var _boss_effects := {}


func _read_boss_effects() -> Dictionary:
	var commands: Dictionary = TBL.get("BOSS_CMD", {})
	if _boss_effects.is_empty() and not commands.is_empty():
		var R = _R()
		for fac: String in commands:
			var line := str(R.bossCmdText(commands[fac], fac)).get_slice(". ", 0).trim_suffix(".")
			for swap: Array in [[" right now", ""], [" for the rest of this round", ""], [" this round", ""], ["All shields refill", "All enemy shields refill"],
					["and every ship ", "and every enemy ship "], ["its ships", "enemy ships"], ["enemy fire loses", "your fire loses"]]:
				line = line.replace(swap[0], swap[1])
			_boss_effects[fac] = line + "."
	return _boss_effects


func _command(id: String, unit_id := "") -> Dictionary:
	# issue 4212: a boss fires its own faction's command (rules.gd BOSS_CMD), whose name wins over an admiral's with the same id
	if unit_id != "":
		var bc = TBL.get("BOSS_CMD", {}).get(str(VU.get(unit_id, {}).get("fac", "")))
		if bc is Dictionary and str(bc.get("id", "")) == id:
			return bc
	var adms = TBL.get("ADMIRALS", {})
	for a in (adms.values() if adms is Dictionary else adms):
		var c = a.get("cmd") if a is Dictionary else null
		if c is Dictionary and str(c.get("id", "")) == id:
			return c
	return {"n": id}


# a burn along a path (fx3d.js animPath timing, with the B2 PACE.move factor)
func _play_move(id, path: Array, charge: bool, ram_target := "") -> void:
	var gen := _gen
	var sv = views.get(id)
	if sv == null or path.is_empty():
		return
	_show_wing(str(id))
	var u: Dictionary = VU.get(id, {})
	var s := 0.0
	var size := float(u.get("size", 0.5))
	var wing := bool(u.get("squadron", false))
	var mass := 0.0 if wing else clampf((size - 0.3) / 0.6, 0.0, 1.0)
	var segments := movement == "segments" and not wing
	var cin := movement != "brisk" and not segments
	var hexes := 0
	for st in path:
		if _jt(st.get("rot")):
			s += float(PACE["rot"])
		else:
			s += 1.0
			hexes += 1
	var turns_only := hexes == 0
	var t_move := game_t
	burns_live += 1
	if burns_live > 1 and args.has("move-trace"):
		print("[move] overlap: %s starts while %d other move(s) burn" % [str(id), burns_live - 1])
	# escort 0, battleship 1, and on past it at half the slope (issue 505: a dreadnought about 1.25, a titan or an ark up
	# to 1.4): speed, spin and ramps by size, so the biggest hulls are the slowest to start, turn and stop, while their
	# moves grow by about a second rather than two (the first strips' full slope made a dreadnought's move 40% longer)
	var live_ship := "%s/%s" % [id, sv.code] if live_cpu_trace.is_valid() else ""
	var live_us := _live_cpu_start()
	var plan_data := _glide_plan_data(sv, u, path, charge, ram_target)
	_live_cpu_end(live_us, "glide_plan_data", live_ship)
	var gopts: Dictionary = plan_data["opts"]
	var jets_only := bool(gopts["thrusters"])
	var per: float = plan_data["pace"]
	var dur := 0.0
	var mv_speed := _action_speed(u, "move", speed, skip)
	sv.speed_k = 1.0
	if segments:
		per = (430.0 if size > 0.8 else 350.0 if size > 0.6 else 280.0) * float(MOVE_PER.get(str(u.get("fac", "")), 1.0))
		dur = minf((per * maxf(s, 0.001) + 260.0) * (0.72 if charge else 1.0) * float(PACE["move"]), 3600.0) / 1000.0
		mv_speed = speed
		sv.play_moves(FLIGHT._move_segments(self, sv, path, mass, args.has("flip-burn") and str(u.get("cls", "")) in FLIP_CLASSES), dur * mv_speed, {"mass": mass})
	else:
		gopts["time_scale"] = mv_speed
		if movement == "brisk":
			gopts["duration"] = minf((per * maxf(s, 0.001) + lerpf(MOVE_LEAD[0], MOVE_LEAD[1], float(gopts["mass"]))) * (0.72 if charge else 1.0), MOVE_CAP) / 1000.0
			if gopts.has("ram_gap"):
				gopts["duration"] = maxf(0.05, float(gopts["duration"]) - 0.10)
		sv.calm = reduce_motion
		live_us = _live_cpu_start()
		sv.play_glide(plan_data["steps"], plan_data["unit_s"], gopts)
		_live_cpu_end(live_us, "play_glide", live_ship)
		dur = sv.path_dur / maxf(mv_speed, 1e-3)
	live_us = _live_cpu_start()
	var move_camera := _want_move_follow(u, hexes, charge) and cam_director.can_follow(game_t)
	if move_camera:
		cam.begin_move_follow(sv)
	if args.has("move-trace"):
		var n_rot := 0
		for st in path:
			n_rot += 1 if _jt(st.get("rot")) else 0
		print("[move] %s %s %s size %.2f hexes %d turns %d dur %.2f s, %.0f ms a hex, speed %.2f" % [str(id), _side(id), str(u.get("cls", "")), size, path.size() - n_rot, n_rot, dur * mv_speed, per * mv_speed, mv_speed])
	var engine_tag := "engine_%s_%s" % [gen, str(id)]
	var move_sfx := sfx
	var scrapes := FLIGHT._scrape_points(self, path)
	move_sfx.move_engine(engine_tag, sv.visual_position, str(u.get("fac", "")), size, jets_only or turns_only, wing)
	var eng_on: bool = gfx != null and gfx.has_method("set_engine")
	# issue 1581 item 5: Burn and fire. The guns that will fire when the hull settles start turning toward the target
	# while it brakes, so the opening volley leaves on the beat the hull stops (the fire still follows the move: RULEBOOK
	# 7.9, nothing moves after it fires)
	# OpenAI review F1/F3: the volley's own mounts and aim point, started at the last brake or earlier when the slowest of
	# those turrets needs more time than is left in the move, so they bear when the hull settles
	var pa: Dictionary = move_aim.get(str(id), {})
	move_aim.erase(str(id))
	var aimed: bool = pa.is_empty() or not cin or gfx == null or not gfx.has_method("pre_aim") or not sv.glide
	var xf_end := Transform3D.IDENTITY
	var aim_need := 0.0
	var aim_at := 1.0
	if not aimed:
		var fin: Array = sv._gl_pose(1.0)
		var par: Node3D = sv.get_parent_node_3d()
		xf_end = Transform3D(Basis(Vector3.UP, float(fin[1])), fin[0] as Vector3)
		if par != null:
			xf_end = par.global_transform * xf_end
		aim_need = float(gfx.pre_aim(str(id), str(pa["target"]), xf_end, int(pa["slot"]), str(pa["wid"]), int(pa["n"]), false))
		aim_at = FLIGHT._pre_aim_at(sv)
	_live_cpu_end(live_us, "move.presentation", live_ship)
	while not _stale(gen) and is_instance_valid(sv) and sv.burning() and not sv.dead:
		# seconds left in the move as it plays now (a hurried move runs faster)
		var left := (1.0 - float(sv.gl_p)) * float(sv.path_dur) * float(sv.speed_k)
		if not aimed and (float(sv.gl_p) >= aim_at or left <= aim_need + 0.25):
			aimed = true
			gfx.pre_aim(str(id), str(pa["target"]), xf_end, int(pa["slot"]), str(pa["wid"]), int(pa["n"]))
		if skip:
			sv.speed_k = float(PACE["skip"])
		if not scrapes.is_empty():
			var at: Vector3 = sv.visual_position()
			for k in range(scrapes.size() - 1, -1, -1):
				var c: Vector3 = scrapes[k]
				if Vector2(at.x - c.x, at.z - c.z).length() < board.HW * 0.45:
					move_sfx.play("evt_asteroid_scrape", {"pos": c, "gain": 0.6 if bool(u.get("squadron", false)) else 1.0})
					scrapes.remove_at(k)
		if eng_on:
			# The main drive follows the forward push (issue 505: a burn to gain speed, a hot low glow while coasting;
			# G4 fx engine level: idle, 2 full burn)
			# issue 1581: a cold drive (a slide, a back-off, braking) is fed below fx_ship's trail threshold, so no bright
			# core or exhaust ribbon is laid while the thrusters do the work
			gfx.set_engine(str(id), (ENGINE_COLD if bool(sv.drive_cold) else _drive_level(float(sv.thrust)) * float(sv.drive_swell())) if cin else clampf(1.0 + float(sv.thrust), 0.5, 2.2))
		if args.has("speed-trace"):   # the hull's speed (hexes a second), spin (degrees a second), drive and jets
			print("[speed] %s %.3f %.2f %.0f %.2f retro %.2f side %.2f aft %.2f turn %.2f" % [str(id), game_t - t_move, sv._vel.length() / board.HW, rad_to_deg(sv._yaw_v), float(sv.thrust), sv.jet_retro, sv.jet_side, sv.jet_aft, sv.jet_turn])
		if move_frames != "":
			await _snap("f")
		else:
			await get_tree().process_frame
	if move_camera and is_instance_valid(cam) and is_instance_valid(sv):
		cam.end_move_follow(sv)
	if is_instance_valid(move_sfx) and move_sfx.is_inside_tree():
		move_sfx.stop_tag(engine_tag, false)
	if _stale(gen) or not is_instance_valid(sv):
		return
	if eng_on:
		gfx.set_engine(str(id), ENGINE_IDLE if cin else 1.0)
	burns_live -= 1
	if not charge and not sv.dead:
		FLIGHT._nudge_neighbours(self, sv)   # issue 2471: idle neighbours share the room (their drawn hulls ease aside)
	if _side(id) == "enemy" and movement != "segments":
		move_s_round[int(V.get("round", 0))] = float(move_s_round.get(int(V.get("round", 0)), 0.0)) + game_t - t_move


const ENGINE_IDLE := 0.35     # the main drive at rest or coasting: a pilot glow, the full plume only when it pushes
const ENGINE_COLD := 0.06     # issue 1581: the drive in a flown move while it is off (under fx_ship's 0.12 trail threshold)


# Issue 4242: the flight and glide planning (paces, rest poses and bands, obstacles, glide steps) lives in battle_flight.gd.
# These facades keep the names the checks and benches call on a battle.
func _escort_k(sk: float, k: float) -> float:
	return FLIGHT._escort_k(sk, k)

func _slide_pace(sk: float) -> float:
	return FLIGHT._slide_pace(sk)

func _flight_half(sv: ShipView, bank_degrees: float, scale := 1.0) -> Vector3:
	return FLIGHT._flight_half(self, sv, bank_degrees, scale)

func _bank_limit(u: Dictionary) -> float:
	return FLIGHT._bank_limit(self, u)

func _hull_obstacles(sv: ShipView, ram_target := "") -> Array:
	return FLIGHT._hull_obstacles(self, sv, ram_target)

func _rest_crowd(sv: ShipView) -> Array:
	return FLIGHT._rest_crowd(self, sv)

func _set_rest_band(u: Dictionary, sv: ShipView) -> void:
	FLIGHT._set_rest_band(self, u, sv)

func _rock_box(q: int, r: int) -> Dictionary:
	return FLIGHT._rock_box(self, q, r)

func _glide_plan_data(sv: ShipView, u: Dictionary, path: Array, charge: bool, ram_target := "") -> Dictionary:
	return FLIGHT._glide_plan_data(self, sv, u, path, charge, ram_target)

func _glide_steps(sv, path: Array, sk: float) -> Array:
	return FLIGHT._glide_steps(self, sv, path, sk)

func _pass_height(sv: ShipView, ov: float, q: int, r: int) -> float:
	return FLIGHT._pass_height(self, sv, ov, q, r)

const HEX_REACH := FLIGHT.HEX_REACH   # one neighbour step (issue 2471)


# the battle's drive level for a flown move. fx_ship.gd reads a level within 0.05 of 1.0 as "moving, no level given"
# and jumps it to 1.6 (audit finding 14); a continuous level passes that band twice a move, so it steps over it.
func _drive_level(thrust: float) -> float:
	var l := lerpf(ENGINE_IDLE, 2.0, thrust)
	if absf(l - 1.0) <= 0.05:
		l = 0.94 if l < 1.0 else 1.06
	return l


# hulls big enough for the flip-and-burn test (R55, --flip-burn): cruisers and up
const FLIP_CLASSES := ["Cruiser", "Carrier", "Battleship", "Dreadnought", "Super-dreadnought", "Battle-barge", "Bio-titan", "Ark", "Tomb-ark"]


func _want_move_follow(u: Dictionary, hexes: int, charge: bool) -> bool:
	return movement != "brisk" and movement != "segments" and not brisk_camera and not reduce_motion and not charge \
		and not skip and not bot and not showcase and not opening and cine_saved.is_empty() and cam is CamRig \
		and u.get("side", "") == "player" and not bool(u.get("squadron", false)) and hexes >= 3


# How long a G4 volley holds the battle, as `total` (the caller waits total * sp): the effect's own length scaled by the
# B2 pace like every other animation (enemy 0.5, tail 0.38, the big-fleet ramp, hurry 0.18, later volleys 0.5), so its
# tail overlaps the next volley (its hits still land on their own timers). A volley that kills waits for its last
# impact, so the death never plays before the blow lands. (Before: done / sp, so the pace cancelled out and every enemy
# volley played at full length.)
# At a paced speed (k < 1) the hold is the browser's own volley length (cap) when G4's effect runs longer, as the browser
# paced it; at full speed (your own first volley) the effect plays out in full.
func _fx_wait(done: float, impacts: Array, sp: float, kills := false, cap := INF) -> float:
	var last := 0.0
	for t in impacts:
		last = maxf(last, float(t))
	var k := maxf(sp, 0.01)
	if k >= 1.0:
		return maxf(done, (last + 0.08) if kills else 0.0)
	# deep in the round budget (very low speed) a killing volley lets go halfway to its last impact: the death starts as
	# the final hits land
	var floor_t := ((last + 0.08) * (0.5 if k < 0.12 else 1.0)) if kills else 0.0
	return maxf(minf(done, cap) * k, floor_t) / k


func _wfam(u: Dictionary, w: Dictionary) -> String:
	var k := str(w["kind"])
	var wid := str(w.get("weapon_id", ""))
	var faction := str(u.get("fac", ""))
	if u.get("squadron", false):
		return "sq"
	match WEAPON_FX.look_of(k, wid, faction):
		"macro":
			if faction == "sunward":
				return "shell"
		"junk":
			return "tracer"
		"nlance":
			return "lance"
	if k == "flak":
		return "flak"
	if k == "torp":
		return "torp"
	if k == "lance":
		return "ion" if wid == "ion" else "lance"
	if k == "gauss":
		return "rail"
	if k == "bio":
		return "spine" if wid == "bioplasma" or (faction == "chorus" and wid == "tendril") else "glob"
	return {"sunward": "las", "meridian": "plasma", "hullbreakers": "tracer", "chorus": "spine", "glasswrights": "needle", "eclipse": "rail"}.get(faction, "shell")


# Keep the existing cut-in eligibility and skip rules. The moment picks the camera pose separately.
func _cine_wants(kind: String, a_id, t_id) -> bool:
	if kind == "kill" and not kill_cam:
		return false
	if cine == "off" or bot or (shots_dir != "" and not args.has("torp-cine")):   # --torp-cine: captures keep the cut-in (issue 1379)
		return false
	if (brisk_camera or _skipped_camera_kinds.has(kind)) and _routine_shot_camera(kind, a_id, t_id):
		return false
	if cine == "all":
		return true
	var t: Dictionary = VU.get(t_id, {})
	match kind:
		"kill":
			return not t.is_empty() and not t.get("squadron", false)   # PT9 note 001: escorts too
		"lance", "torp", "nova":
			return true
		"volley":
			return (_flagship_camera(a_id, t_id) and _unit_is_big(a_id)) or _capital_volley_at_low_hull(a_id, t_id)
	return false


# Issue 4471: the one size rule for this file's cameras, shockwave and music, by class (HT.fx_band), as the effects decide.
# Only a bare test row names no class, and that one falls back on its size.
static func _unit_fx_band(u: Dictionary) -> String:
	var cls := str(u.get("cls", ""))
	if cls != "":
		return HT.fx_band(cls)
	var size := float(u.get("size", 0.0))
	return "capital" if size > 0.8 else ("cruiser" if size >= 0.7 else "small")


func _unit_is_big(id) -> bool:
	var u: Dictionary = VU.get(id, {})
	return bool(u.get("flagship", false)) or _unit_fx_band(u) != "small"


func _unit_is_capital(id) -> bool:
	var u: Dictionary = VU.get(id, {})
	return bool(u.get("flagship", false)) or _unit_fx_band(u) == "capital"


func _flagship_camera(a_id, t_id) -> bool:
	return bool(VU.get(a_id, {}).get("flagship", false)) or bool(VU.get(t_id, {}).get("flagship", false))


func _capital_volley_at_low_hull(a_id, t_id) -> bool:
	var t: Dictionary = VU.get(t_id, {})
	return _unit_is_big(a_id) and not t.is_empty() \
		and float(disp.get(t_id, {}).get("hp", t.get("hp", 1))) <= float(t.get("maxHp", 1)) * 0.35


func _routine_shot_camera(kind: String, a_id, t_id) -> bool:
	return kind in ["lance", "torp", "volley"] \
		and (kind != "volley" or not _capital_volley_at_low_hull(a_id, t_id))


func _on_manual_camera() -> void:
	cam_director.notify_manual(game_t)
	_kill_pan_press = null
	if not _follow_ship.is_empty():
		_end_enemy_follow(false)
	if _kill_cut_holding():
		_kill_skip(false)
	elif _routine_shot_cut != "":
		_cine_release(true, false)
		if _shot_cut_timer != null:
			_shot_cut_timer.time_left = 0.0
	elif not cine_saved.is_empty():
		# issue 4212 P0: the player took the camera mid-cut; plates and letterbox come back now and the
		# camera stays where the player put it (no snap back to the saved pose)
		_cine_release(true, false)


func _follow_enemy_activation(id) -> void:
	var routine := not _flagship_camera(null, id)
	if not follow or bot or (routine and _skipped_camera_kinds.has("follow")):
		_end_enemy_follow()
		return
	if not cam_director.request_follow(str(id), game_t):
		return
	_follow_ship = str(id)
	_routine_follow = routine
	if opening:
		return
	if cam_saved.is_empty():
		cam_saved = {"t": Vector3(cam.t.x, maxf(cam.t.y, 0.0), cam.t.z)}
	hud.fold_log_for_follow(true)
	var fp := _pos(id)
	fp.y = maxf(fp.y, 0.0)
	cam.t = cam.t.lerp(fp, 0.6)
	cam.t.y = maxf(cam.t.y, 0.0)
	_frame_pair(_follow_ship)


func _end_enemy_follow(restore := true) -> void:
	if not cam_saved.is_empty():
		if restore:
			var saved_t: Vector3 = cam_saved["t"]
			cam.t = Vector3(saved_t.x, maxf(saved_t.y, 0.0), saved_t.z)
		cam_saved = {}
	_follow_ship = ""
	_routine_follow = false
	cam_director.release_follow()
	if is_instance_valid(hud) and hud is HUD:
		hud.fold_log_for_follow(false)


func _frame_pair(first: String, second := "", regions: Array[Rect2] = []) -> void:
	if not is_instance_valid(cam) or not is_instance_valid(hud) or not is_instance_valid(views.get(first)) or views[first].dead or not cine_saved.is_empty():
		return
	if regions.is_empty():
		var frame: Dictionary = hud.battle_frame(true)
		regions = CamRig.clear_regions(frame.area, frame.covers)
	var other := _pos(second) if is_instance_valid(views.get(second)) and not views[second].dead else Vector3.INF
	# Issue 4302: the objective hex stays in the clear part of the board too, whenever it fits at today's zoom. The ship
	# and its target go last each time, so they always win; two rounds settle the three together.
	var goal := _objective_hex_point()
	if goal != Vector3.INF:
		var whole := _hex_regions(goal, regions)
		cam.keep_clear(_pos(first), goal, whole)
		if other != Vector3.INF:
			cam.keep_clear(_pos(first), other, regions)
			cam.keep_clear(_pos(first), goal, whole)
	cam.keep_clear(_pos(first), other, regions)


# The clear regions, each drawn in by a hex's reach on screen, so a centre inside one has its whole hex in view.
func _hex_regions(at: Vector3, regions: Array[Rect2]) -> Array[Rect2]:
	if cam.is_position_behind(at):
		return regions
	var reach := cam.unproject_position(at).distance_to(cam.unproject_position(at + Vector3(board.HS, 0.0, 0.0)))
	var out: Array[Rect2] = []
	for r in regions:
		if minf(r.size.x, r.size.y) > reach * 2.5:
			out.append(r.grow(-reach))
	return regions if out.is_empty() else out


# The board point of an objective that is one hex (the relay, the station), INF for the others: an exit edge is a whole
# side of the board, and a flagship or a transport moves.
func _objective_hex_point() -> Vector3:
	var o = V.get("obj")
	return _fixed_objective if o is Dictionary and o.get("hex") is Dictionary else Vector3.INF


func _frame_planning() -> void:
	if opening or busy or ended or bot or showcase or warming or retiring or quitting or api == null or api.phase != "player":
		return
	if (cam is CamRig and cam.manual_camera_active()) or not cam_director.can_follow(game_t):
		return
	if VU.get(sel, {}).get("side", "") == "player":
		_frame_pair(sel, target)


func _skip_current_camera_kind() -> void:
	var kind := _routine_shot_cut
	if kind != "":
		_cine_release(false)
		if _shot_cut_timer != null:
			_shot_cut_timer.time_left = 0.0
	elif cine_saved.is_empty() and _routine_follow:
		kind = "follow"
		_end_enemy_follow()
	else:
		return
	_skipped_camera_kinds[kind] = true
	hud.toast("%s skipped for this battle." % ROUTINE_CAMERA_NAMES[kind])


func _cine_frame(a_id, t_id, kind := "volley", calm_override := false) -> void:
	if kind == "kill" and not kill_cam:
		return
	var attacker = views.get(a_id)
	var victim = views.get(t_id)
	var source_len: float = attacker.L if is_instance_valid(attacker) else 6.0
	var target_len: float = victim.L if is_instance_valid(victim) else 6.0
	var source := _pos(a_id)
	var target := _pos(t_id)
	var calm := reduce_motion or calm_override
	var blockers := _cut_blockers(t_id) if not calm and CamRig.shot_cut_uses_impact(kind, source, target) else []
	_cine_enter(cam.shot_cut(kind, source, target, source_len, target_len, calm, blockers))


func _cine_enter(pose: Dictionary, hold := false) -> void:
	_kill_pan_press = null
	if cine_saved.is_empty():
		cine_saved = cam.cut_pose()
		if cine_saved.has("t"):
			var st: Vector3 = cine_saved["t"]
			cine_saved["t"] = Vector3(st.x, maxf(st.y, 0.0), st.z)
	cam.enter_cut(pose, hold)
	hud.letterbox(true)


func _cine_release(count_cooldown := true, restore_pose := true) -> void:
	if _death_dof and cam != null:
		cam.set_close_dof(false, 0.0, true)   # issue 4283: the blur eases out as the camera flies back
	cam_director.release_cut(game_t, count_cooldown)
	if cine_saved.is_empty():
		return
	_routine_shot_cut = ""
	if restore_pose:
		cam.return_from_cut(cine_saved)
	cine_saved = {}
	var victim: ShipView = views.get(_cut_plate_target)
	if is_instance_valid(victim) and victim.dead:
		_retire_dead_plate(_cut_plate_target, victim)
	_cut_plate_attacker = ""
	_cut_plate_target = ""
	hud.letterbox(false)
	recording_cue.emit("cut_end", "")


func _step_cut_overlays(dt: float) -> void:
	var board_view := cine_saved.is_empty()
	var alpha := move_toward(_cut_overlay_alpha, 1.0 if board_view else 0.0, dt / (0.60 if board_view else 0.16))
	if alpha == 1.0 and _cut_overlay_alpha == 1.0:
		return
	_cut_overlay_alpha = alpha
	if is_instance_valid(_blast_rim):
		(_blast_rim.material_override as ShaderMaterial).set_shader_parameter("fade", float(board_view) if reduce_motion or reduce_flashing else alpha)
	if is_instance_valid(board):
		board.set_cut_overlay_alpha(alpha)
	# Ordinary cut-ins still fade the plate layer. During a kill it draws only the two participants.
	if is_instance_valid(hud) and is_instance_valid(hud.plates_root):
		hud.plates_root.modulate.a = 1.0 if not board_view and not _cut_plate_target.is_empty() else alpha
	for sv in views.values():
		if is_instance_valid(sv):
			sv.set_cut_overlay_alpha(alpha)


const SHOT_TAIL_MS := 520.0   # issue 4765: how long a shot's cut stays on a target that lives


func _play_fire(e: Dictionary, grp: Array) -> void:
	var chain_next := _chain_next_fire
	_chain_next_fire = false
	var gen := _gen
	var a_id = e["unit"]
	var t_id = e["target"]
	var shots: Array = e["shots"]
	var hits: Array = []
	var shield_short: Dictionary = {}
	var sys_txt := ""
	for g in grp:
		if g["t"] == "hit":
			if g.get("shield_short", false):
				shield_short = g
			else:
				hits.append(g)
		elif g["t"] == "system":
			sys_txt = str(g["text"])
	if not bot and not showcase and _side(a_id) == "enemy":
		var guns: Array = VU.get(a_id, {}).get("weapons", [])
		var wi := int(e["weapon"]) if e.get("weapon") != null else -1
		var firing := str(guns[wi]["name"]) if wi >= 0 and wi < guns.size() else str(e.get("kind", "")).capitalize()
		hud.set_enemy_fire(str(a_id), firing)
		if _follow_ship == str(a_id) and not opening and cam_director.can_follow(game_t):
			_frame_pair(_follow_ship, str(t_id))
	var ckind := "lance" if str(e["kind"]) == "lance" else "torp" if str(e["kind"]) == "torp" else "volley"
	var pd_dict: Variant = e.get("pd_by_shot")
	var pd_size := (pd_dict as Dictionary).size() if pd_dict is Dictionary else 0
	var pd_val := int(e["pd"]) if e.get("pd") != null else 0
	var pd_count := maxi(pd_val, pd_size)
	var kills_target := _volley_kills_target(str(t_id), hits, shield_short)
	var burst := bool(e.get("burst", false))
	var routine_shot := _routine_shot_camera(ckind, a_id, t_id)
	var cined := false
	if _cine_wants(ckind, a_id, t_id) or cam_director.is_chain_active_for(str(a_id)):
		var cut_mode := cam_director.request_shot_cut(ckind, str(a_id), str(t_id), game_t, shots, pd_count, hits, kills_target, burst, routine_shot)
		if cut_mode == "enter":
			cined = true
			_cine_frame(a_id, t_id, ckind)
			_routine_shot_cut = ckind if routine_shot else ""
			recording_cue.emit("cut_start", "%s: %s to %s" % [ckind, _name(a_id), _name(t_id)])
			await wait(320.0, _routine_shot_cut != "")
			if _stale(gen):
				return
		elif cut_mode == "hold":
			cined = not cine_saved.is_empty()
		elif cut_mode == "reframe":
			cined = not cine_saved.is_empty()
			if cined:
				# Smoothly reframe to the next target keeping the current orbit azimuth/beta (no +/-180 flip).
				_cine_frame(a_id, t_id, ckind, true)
				await wait(120.0, _routine_shot_cut != "")
				if _stale(gen):
					return
	var u: Dictionary = VU.get(a_id, {})
	var fac := str(u.get("fac", "meridian"))
	var fam := _wfam(u, e)
	var wid := str(e.get("weapon_id", ""))   # issue 1752: the weapon's own recorded sound (a faction.weapon_id cue variant)
	var n := shots.size()
	# issue 3111 run 2 telemetry: every attack's chance, each shot's result and the enemies its gun could not see, in the
	# game log (godot.log on the PC), so a "miss that hit" or a blocked shot can be checked after a playtest
	print("[shot] r%s %s %s at %s: %s%% %s blocked=%s" % [str(V.get("round", "?")), str(a_id), str(e.get("weapon_id", "")), str(t_id),
		str(e.get("hc", "?")), "".join(shots.map(func(x): return "H" if x else "m")), str(e.get("blocked", []))])
	var from := _pos(a_id) + Vector3(0, 1.6, 0)
	var to := _pos(t_id) + Vector3(0, 1.2, 0)
	var nf := int(fired_in_act.get(a_id, 0))
	fired_in_act[a_id] = nf + 1
	# the batch has already set the pace of a first volley, so only a later one takes another step
	var sp := _action_speed(u, "volley", speed, skip, true) if nf > 0 else speed
	var col: Color = FLOOK.weapon(fac)
	var tsv = views.get(t_id)
	var L: float = tsv.L if tsv != null else 10.0
	var shield_col: Color = FLOOK.shield(str(VU.get(t_id, {}).get("fac", "meridian")))
	var total := 0.0
	var fx_start := -1.0
	var short_at := 0.0
	var hi := 0
	# the browser's own length for this volley (fx3d.js timing), the cap for a paced wait
	var btot := (0.32 + n * 0.25 + 0.15) if fam in ["lance", "ion"] else ((0.32 + n * 0.12 + 0.84) if fam == "torp" else (n * 0.07 + 0.49))
	# issue 1211: what each landing hit does: its number, and the shield break with
	# "Shields down" on the hit that empties the shield (the last hit the shield absorbed), not after the volley
	var land := {"t_id": str(t_id), "numbers": true, "sh": 0.0, "hull": 0.0, "crit": false, "break_k": shield_break_hit(hits),
		"downs": [], "section_downs": {}, "tsv": tsv, "L": L, "shield_col": shield_col, "left": hits.size(), "ended": false,
		"regen_unlocks": int(regen_unlocks.get(t_id, 0)), "display": disp.get(t_id)}
	land["break_k"] = section_break_hit(grp, int(land["break_k"]))
	land["break_weight"] = WeaponWeight.hit(WeaponWeight.fire(wid), WeaponWeight.Severity.HEAVY)
	var hit_index := -1
	for g in grp:
		if g["t"] == "hit" and not g.get("shield_short", false):
			hit_index += 1
		elif g["t"] == "shield_down":
			land["downs"].append(g)
		elif g["t"] == "section_down":
			# The rules emit the section loss after the hit that caused it.
			var losses: Array = land["section_downs"].get(hit_index, [])
			losses.append(g)
			land["section_downs"][hit_index] = losses
	_aim_on(a_id, t_id, land)
	for g in land["section_downs"].get(-1, []):
		_plate_section_down(str(g["unit"]), str(g["section"]))
	if args.has("torp-shots") and fam == "torp":   # issue 1379 capture: the flight and the hit, close on the pair
		var tag := "r%s_%s" % [str(V.get("round", 1)), str(a_id)]
		print("TORP_FIRE %s weapon=%s shots=%d pd=%d" % [tag, str(e.get("kind", "")), (e.get("shots", []) as Array).size(), int(e.get("pd", 0))])
		if args.has("torp-ft"):
			# frame time through the whole salvo and its wake (Artoo on PR 1416), at the battle camera and with no
			# picture taken, so the reading is the game's own
			torp_ft = {"tag": tag, "until": game_t + 3.5, "ms": []}
		else:
			var launch := args.has("torp-launch")   # the launch itself: close on the firing ship, dense frames (a clip)
			torp_snapped += 1
			if args.has("torp-max") and torp_snapped > int(args["torp-max"]):   # --torp-max N: only the first N salvos
				launch = false
			if float(args.get("torp-cam", 34)) > 0.0:     # --torp-cam 0: the battle camera as the player has it
				cam.focus(from if launch else _pos(t_id).lerp(from, 0.35), float(args.get("torp-cam", 34)))
			if launch:
				var fdt := float(args.get("torp-dt", 0.05))
				for fi in int(1.8 / fdt):     # 0 to 1.8 s: hatch, push out, ignition, the turn and the run in
					_at_fx(fi * fdt, func() -> void: _snap("tl_%s_%03d" % [tag, fi]))
			elif not args.has("torp-max") or torp_snapped <= int(args["torp-max"]):
				for fi in 12:     # 0.5 to 2.7 s: launch, flight, hit or interception, and the wake cooling after it
					var at := 0.5 + fi * 0.2
					_at_fx(at, func() -> void: _snap("tp_%s_%02d" % [tag, fi]))
	if gfx != null and gfx.has_method("volley"):
		var live_us := _live_cpu_start()
		fx_start = float(gfx.now)
		var target_dies := dying.has(str(t_id))
		var target_fx = gfx.ship(str(t_id)) if target_dies and gfx.has_method("ship") else null
		var hull_inverse: Transform3D = target_fx.xf().affine_inverse() if target_fx != null else Transform3D.IDENTITY
		var hl: Array = []
		for h in hits:
			hl.append({"shield": h["shield"], "hull": h["hull"], "section": h.get("section", ""), "crit": h["crit"],
				"shieldFraction": h.get("shieldFraction", -1.0), "armorFraction": h.get("armorFraction", 0.0),
				"killed": h.get("killed", false),
				# issue 2436 (Codex on PR 2461): the exact killing contact, as the sound resolves it (_sound_hit_tier), so the
				# weapon layers size a killing blow at the KILL tier (R493); today's effects never read it
				"fatal": _fatal_hit_stamps.has(h.get("hit_stamp"))})
		var r: Dictionary = gfx.volley(str(a_id), str(e["kind"]), str(t_id), {"weapon_id": str(e.get("weapon_id", "")), "slot": int(e["weapon"]) if e.get("weapon") != null else -1, "shots": shots, "hits": hl, "quad": int(e["quad"]), "pd": pd_val, "pd_by_shot": pd_dict if pd_dict is Dictionary else {},
			"burst": bool(e.get("burst", false)),   # issue 3123: a Spread Pattern burst draws on the target, not past it
			"break_k": int(land["break_k"]) if not (land["downs"] as Array).is_empty() else -1})
		_live_cpu_end(live_us, "gfx.volley", a_id)
		if target_dies:
			# FX points include misses. Pair each landed shot with its hit, in the hull frame used to aim it.
			var points: Array = r.get("points", [])
			var k := 0
			var fatal_contact: Variant = null
			var fatal_shot := -1
			var fatal_found := false
			for i in shots.size():
				if not shots[i] or k >= hits.size():
					continue
				var contact = hull_inverse * points[i] if target_fx != null and i < points.size() else null
				_remember_death_hit(hits[k], wid, contact)
				# The exact killing hit when the rules stamped one, else the last hit that reached the hull.
				if contact != null and not fatal_found and float(hits[k]["hull"]) > 0.0:
					fatal_contact = contact
					fatal_shot = i
					fatal_found = _hit_kills(hits[k])
				k += 1
			# Issue 4382: the rules have already settled this kill, so the wreck is cut while the shots are in the air.
			if kills_target and target_fx != null and gfx.has_method("prestart_lethal_cut"):
				# The killing shot's own line: its gun can sit well off the ship's centre.
				var muzzles: Array = r.get("muzzles", [])
				var shot_line := to - from
				if fatal_shot >= 0 and fatal_shot < muzzles.size():
					shot_line = (points[fatal_shot] as Vector3) - (muzzles[fatal_shot]["p"] as Vector3)
				if not shield_short.is_empty() and not hits.any(_hit_kills):
					fatal_contact = null   # the short after them kills, and shows where when it lands (_standalone_hit_impact)
				gfx.prestart_lethal_cut(str(t_id), str(_batch_death_causes.get(str(t_id), "blast")), fatal_contact,
					(hull_inverse.basis * shot_line).normalized())
		land["pts"] = r.get("hit_pts", [])   # issue 1239: each hit's shield point, so the failure aims at the breaking shot
		# issue 1211: lance and torpedo cues on the effect's own fire times, on the effect clock (they played at 0 before)
		var fires: Array = r.get("fires", [])
		land["fires"] = fires   # (the effect's own fire times, one per shot; the timing check reads them)
		var fire0 := float(fires.min()) if not fires.is_empty() else -1.0
		if fire0 >= 0.0:
			shot_at[str(a_id)] = float(gfx.now) + fire0   # issue 1581: the first muzzle of this volley, on the effect clock
		if fam in ["lance", "ion"]:
			if not fires.is_empty():
				sfx.lance(fam == "ion", fac, from, fire0, _at_fx, fires, wid)
		elif fam == "torp":
			if not fires.is_empty():
				sfx.torp(fac, from, fire0, _at_fx, wid, fires)
		else:
			# issue 506: one gun cue per shot, on the fire times the fx layer used for its muzzle effects
			var style = null if fam == "sq" else fam if fam in ["spine", "glob", "plasma", "las", "tracer", "needle", "rail"] else "shell"
			if wid == "gauss" and fire0 >= 0.0:
				sfx.gauss_charge(from, fire0, _at_fx)   # issue 1752: once per volley, ending on the first shot
			for i in mini(fires.size(), n):
				sfx.gun(str(e["kind"]), fam == "sq", style, from, float(fires[i]), fac, wid, _at_fx)
		var imp: Array = r.get("impacts", [])
		var tfac := str(VU.get(t_id, {}).get("fac", ""))
		# issue 1211: the fx gives one arrival per SHOT (misses too); each hit lands on its own shot's arrival, on the
		# effect clock (hit pause slows it), with its sound, its HP drop, its number and any shield break it causes
		var arr := hit_arrivals(shots, imp, hits.size())
		var surf_arr := hit_arrivals(shots, r.get("surface_impacts", imp) as Array, hits.size())
		var break_hit_k := int(land["break_k"]) if (land["downs"] as Array).any(func(g: Dictionary) -> bool: return str(g.get("unit", "")) == str(t_id)) else -1
		if not shield_short.is_empty():
			short_at = (0.3 if arr.is_empty() else float(arr.max())) + WEAPON_FX.BREAK_HULL_BEAT
		for k in hits.size():
			var at: float = float(arr[k])
			var surf_at: float = maxf(at, float(surf_arr[k]))
			var h: Dictionary = hits[k]
			var tier := _sound_hit_tier(h)
			var kk := k
			var shield_only := float(h["shield"]) > 0.0 and float(h["hull"]) <= 0.0 and tier != WeaponWeight.Severity.KILL and not _armor_glance_hit(h)
			var clean_break := kk == break_hit_k and shield_only
			var left := float(h["shieldFraction"]) if h.get("shieldFraction") != null else -1.0   # the pool after this hit
			var play_hit_sfx := func() -> void:
				if tier == WeaponWeight.Severity.GRAZE: sfx.armor_glance(fam, tfac, _pos(t_id), _at_fx, fac, wid)
				elif clean_break: _acid_break_bite(fac, tfac, wid, tier, _pos(t_id))
				else: sfx.impact(fam, tfac, _pos(t_id), tier, _at_fx, fac, wid, shield_only, left)
			if not clean_break and surf_at > at + 0.0001:
				_at_fx(at, func() -> void: _land_hit(t_id, h, kk, land))
				_at_fx(surf_at, play_hit_sfx)
			else:
				_at_fx(at, func() -> void:
					_land_hit(t_id, h, kk, land)
					play_hit_sfx.call())
		total = _fx_wait(float(r.get("done", 0.6)), imp, sp, dying.has(str(t_id)), btot)
	elif fam in ["lance", "ion"]:
		var fires: Array = []
		total = 0.32 + n * 0.25 + 0.15
		for i in n:
			var dl := (0.32 + i * 0.25) * sp
			fires.append(dl)
			var hit: bool = shots[i]
			var end := to if hit else to + (to - from).normalized() * 30.0 + Vector3(randf_range(-6, 6), 0, randf_range(-6, 6))
			fx.beam(from, end, col, 0.22 * sp, dl, 1.0 if fam == "lance" else 1.3)
			if hit and hi < hits.size():
				_schedule_impact(t_id, hits[hi], dl + 0.05 * sp, L, shield_col, fam, hi, land, fac)
				hi += 1
		if not fires.is_empty():
			sfx.lance(fam == "ion", fac, from, float(fires[0]), _at_fx, fires, wid)
	elif fam == "torp":
		var fires: Array = []
		total = 0.32 + n * 0.12 + 0.84
		for i in n:
			var dl := (0.32 + i * 0.12) * sp
			fires.append(dl)
			fx.bolt(from, to, col, 0.8 * sp, dl, 2.2, not shots[i])
			if shots[i] and hi < hits.size():
				_schedule_impact(t_id, hits[hi], dl + 0.8 * sp, L, shield_col, fam, hi, land, fac)
				hi += 1
		if not fires.is_empty():
			sfx.torp(fac, from, float(fires[0]), _at_fx, wid, fires)
	else:
		total = n * 0.07 + 0.49
		var style = null if fam == "sq" else fam if fam in ["spine", "glob", "plasma", "las", "tracer", "needle", "rail"] else "shell"
		for i in n:
			var dl := i * 0.07 * sp
			var off := Vector3(randf_range(-1, 1), randf_range(-0.3, 0.6), randf_range(-1, 1)) * 0.25 * float(VU.get(a_id, {}).get("size", 0.5)) * 10.0
			fx.bolt(from + off, to, col, 0.24 * sp, dl, 1.1 if fam != "rail" else 1.5, not shots[i])
			sfx.gun(str(e["kind"]), fam == "sq", style, from, dl, fac, wid, _at_fx)
			if shots[i] and hi < hits.size():
				_schedule_impact(t_id, hits[hi], dl + 0.24 * sp, L, shield_col, fam, hi, land, fac, wid)
				hi += 1
	# A short lands after the shield break even when the volley is hurried, before its death can start.
	var hold := maxf(total * sp, short_at)
	var capture_at := 0.0
	var reached_capture := true
	if shots_dir != "" and fire_shots < 4 and bot:
		fire_shots += 1
		capture_at = hold * 0.55
		reached_capture = await _wait_volley(fx_start, capture_at)
		if _stale(gen):
			return
		if reached_capture:
			_snap("fire_%d" % fire_shots)
	if reached_capture:
		await _wait_volley(fx_start, hold, capture_at)
	if _stale(gen):
		return
	if not shield_short.is_empty():
		if _volley_display_current(land):
			_apply_hit(shield_short)
		_standalone_hit_impact(shield_short, false)
	# the log line and the floating numbers (battle.js fireWeapon)
	var sh_sum := 0.0
	var hull_sum := float(shield_short.get("hull", 0.0))
	var crits := 0
	for h in hits:
		sh_sum += float(h["shield"])
		hull_sum += float(h["hull"])
		if h["crit"]:
			crits += 1
	var parts: Array = []
	if int(e.get("pd", 0)) > 0:
		parts.append("%d shot down by point defense" % int(e["pd"]))
	if hits.is_empty():
		parts.append("all shots miss")
		_rules_float(t_id, "Near miss" if e.get("burst", false) else "Miss", "#9a9384", 0.0)   # issue 3111: a torpedo burst follows
	else:
		if sh_sum > 0:
			parts.append("%d to %s shields" % [int(sh_sum), QUAD_NAME[int(e["quad"])]])
		if hull_sum > 0:
			parts.append("%d hull" % int(hull_sum))
		if sh_sum <= 0 and hull_sum <= 0:
			parts.append("no damage")
		# (issue 1211: the numbers rose on each hit as it landed, _land_hit)
	if crits > 0:
		parts.append("%d criticals" % crits if crits > 1 else "critical")
	_log("%s fires %s at %s: %s.%s" % [_name(a_id), str(e["name"]), _name(t_id), ", ".join(parts), " " + sys_txt + "!" if sys_txt != "" else ""], _who(a_id))
	if hits.is_empty():
		_shield_downs(land)   # (a break with no hit to carry it: as before, at the end)
	_comms_section_losses(grp)
	for g in grp:
		if g["t"] == "burning":
			_play_burning_callout(g)
		elif g["t"] == "log":
			hud.add_log(str(g.get("text", "")), str(g.get("kind", "")) if g.get("kind") != null else "")
		elif g["t"] == "float":
			var gdy = g.get("dy")
			_rules_float(g.get("unit"), str(g.get("text", "")), str(g.get("color", "#d0a64b")), float(gdy) if gdy != null else 0.0)
		elif g["t"] == "section_down":   # issue 1481 review: the section loss rides in its volley now, so its log line plays here
			var sec := str(g["section"])
			_log("%s: %s destroyed. %s" % [_name(g["unit"]), SEC_NAME.get(sec, sec), "Forward weapons silenced." if sec == "prow" else "Flank guns and shield generator gone." if sec == "mid" else "Engines crippled."], "e" if _side(g["unit"]) == "player" else "p")
	await wait(80.0)
	if cined and not _stale(gen):
		if kills_target and not kill_cam:
			# Skip the cold-wreck hold. Let the flight home finish before even a fast Chorus breakup.
			_cine_release()
			while cam.is_processing() and cam._cut_return_elapsed < CamRig.CUT_RETURN_S:
				await get_tree().process_frame
				if _stale(gen) or quitting:
					return
		elif chain_next and cam_director.is_chain_active_for(str(a_id)) and not cine_saved.is_empty():
			await wait(140.0, _routine_shot_cut != "")
			if _stale(gen):
				return
		else:
			# PT9 note 001: a killing shot keeps its cut for the kill cut to take over (_kill_frame). A wreck whose own cut
			# is not ready yet gets the longer tail to become so.
			var hand_off := kills_target and _kill_cut_follows(a_id, t_id)
			if not hand_off:
				await wait(900.0 if kills_target else SHOT_TAIL_MS, _routine_shot_cut != "")
				if _stale(gen):
					return
				hand_off = kills_target and _kill_cut_follows(a_id, t_id)
			if not hand_off:
				_cine_release()
	# the marker stays until the volley is over and its last hit has landed (a paced volley lets go before its tail)
	land["ended"] = true
	if int(land["left"]) <= 0:
		_aim_off(land)


func _wait_volley(start: float, target: float, elapsed := 0.0) -> bool:
	if start >= 0.0:
		if not is_instance_valid(gfx):
			return false
		return await _await_fx(start + target)
	await get_tree().create_timer(target - elapsed, false).timeout
	return true


# Issue 1211: the arrival time of each hit (battle_volley_math.gd, issue 4242).
static func hit_arrivals(shots: Array, impacts: Array, n_hits: int) -> Array:
	return VOLLEY.hit_arrivals(shots, impacts, n_hits)


# Issue 1481 review: the notes a mid-volley section loss sends between two hits (its callout over the target, its log line)
# The volley a fire event at i carries: its hits, systems, fires, section losses and breaks on the target, and the notes a
# section loss sends between two of its hits (issue 1481 review: so the later hits keep their own impacts). Returns the
# index after the last one.
# Issue 3111 (Ryan, Dec 6 playtest: "miss" on a volley that hit): an ignite callout before the first hit, a shooter's
# rider callout ("+10% flank") or a system hit between two hits ended the group early, so the volley played as "Miss"
# while its hits landed afterwards on their own. Notes over the target or the shooter now carry on to any of the volley's
# own events, and the group holds no more hits than the shots that landed (a torpedo burst after a miss stays its own).
static func volley_end(evs: Array, i: int) -> int:
	var tgt := str(evs[i]["target"])
	var by := str(evs[i].get("unit"))
	var left := 0
	for s in evs[i].get("shots", []):
		if s:
			left += 1
	if not evs[i].has("shots"):
		left = 1 << 30   # a hand-made fire event with no shot list: no cap (the rules always send one)
	var j := i + 1
	while j < evs.size():
		if _volley_own(evs[j], tgt):
			if evs[j]["t"] == "hit" and not evs[j].get("shield_short", false):
				if left <= 0:
					break
				left -= 1
			j += 1
			continue
		var k := j
		while k < evs.size() and volley_note(evs[k], tgt, by):
			k += 1
		if k > j and k < evs.size() and _volley_own(evs[k], tgt) and (left > 0 or evs[k]["t"] == "shield_down"):
			j = k
			continue
		break
	return j


# Issue 4554: the rules send an area blast after the hits it threw (after the whole volley when one set it off), so its
# picture used to go off behind them. Returns each such hit's event index -> its blast's index. A blast claims its victims'
# hits walking back from itself, the last victim first; a hit a volley already plays, or one another blast claimed, is not
# its own. A blast with no hit of its own (the ion pulse) is not listed and plays where the rules put it.
const BLAST_WALK_STOPS := ["activation", "round", "side", "move", "undo"]
const QUIET_BLASTS := ["chain_boom", "pyre_nova", "ram_splash", "arc_flash"]   # their hits carry the blast's kind (rules.gd _quietHit)
static func blast_leads(evs: Array) -> Dictionary:
	var out := {}
	if not evs.any(func(e): return e["t"] == "aoe_blast"):
		return out
	var in_volley := {}
	var i := 0
	while i < evs.size():
		var end := volley_end(evs, i) if evs[i]["t"] == "fire" else i + 1
		for k in range(i + 1, end):
			in_volley[k] = true
		i = end
	for b in evs.size():
		if evs[b]["t"] != "aoe_blast":
			continue
		var kind := str(evs[b].get("kind", ""))
		var left: Array = evs[b].get("targets", []).filter(func(v): return v is Dictionary)
		var k := b - 1
		while k >= 0 and not left.is_empty() and evs[k]["t"] not in BLAST_WALK_STOPS:
			var h: Dictionary = evs[k]
			if h["t"] == "hit" and not in_volley.has(k) and not out.has(k) \
					and (str(h.get("fx_look", "")) == kind if kind in QUIET_BLASTS else bool(h.get("float", true))):
				for v in range(left.size() - 1, -1, -1):
					if str(h.get("target")) == str(left[v].get("unit")) and _same_loss(h, left[v], "hull") and _same_loss(h, left[v], "shield"):
						out[k] = b
						left.remove_at(v)
						break
			k -= 1
	return out


static func _same_loss(a: Dictionary, b: Dictionary, pool: String) -> bool:
	return is_equal_approx(float(a[pool]) if a.get(pool) != null else 0.0, float(b[pool]) if b.get(pool) != null else 0.0)


# Issues 3775 and 4128: the rules' summary floats a volley or a lone hit already drew (battle_volley_math.gd, issue 4242).
static func volley_echoes(evs: Array, i: int, j: int) -> Dictionary:
	return VOLLEY.volley_echoes(evs, i, j)

static func hit_echoes(evs: Array, i: int) -> Array[int]:
	return VOLLEY.hit_echoes(evs, i)


static func _volley_own(g: Dictionary, tgt: String) -> bool:
	return g["t"] in ["hit", "system", "shield_down", "burning", "section_down"] and str(g.get("target", g.get("unit"))) == tgt


static func volley_note(g: Dictionary, target, by = null) -> bool:
	return g["t"] == "log" or (g["t"] == "float" and (str(g.get("unit")) == str(target) or (by != null and str(g.get("unit")) == str(by))))


# Issues 1211 and 1481: the hit that breaks the shield (battle_volley_math.gd, issue 4242).
static func section_break_hit(grp: Array, k: int) -> int:
	return VOLLEY.section_break_hit(grp, k)

static func shield_break_hit(hits: Array) -> int:
	return VOLLEY.shield_break_hit(hits)


# Issue 1211: run f after `at` seconds of the effect clock (the clock the impacts were planned on, which hit pause and
# the kill beat slow); the scene timer when the G4 effects are not in the build.
func _torp_ft_step(dt: float) -> void:
	var ms: Array = torp_ft["ms"]
	ms.append(dt * 1000.0)
	if game_t < float(torp_ft["until"]):
		return
	var sorted := ms.duplicate(); sorted.sort()
	var total := 0.0
	for x in sorted: total += float(x)
	var n := sorted.size()
	var rep := {"tag": torp_ft["tag"], "frames": n, "mean_ms": total / maxf(n, 1), "p95_ms": sorted[int(n * 0.95)] if n > 0 else 0.0,
		"max_ms": sorted.back() if n > 0 else 0.0, "over_16_7": sorted.filter(func(x): return x > 1000.0 / 60.0).size(),
		"fps_cap": Engine.max_fps, "vsync": DisplayServer.window_get_vsync_mode()}
	print("TORP_FT %s" % JSON.stringify(rep))
	if not shots_dir.is_empty():
		var f := FileAccess.open(shots_dir.path_join("ft_%s.json" % torp_ft["tag"]), FileAccess.WRITE)
		if f != null: f.store_string(JSON.stringify(rep, "  "))
	torp_ft = {}


func _ability_recovers_shield(id: String, batch_view: Dictionary) -> bool:
	if not disp.has(id) or float(disp[id].get("shp", 0.0)) >= 1.0:
		return false
	if not is_instance_valid(views.get(id)):
		return false
	for u in batch_view.get("units", []):
		if str(u.get("id", "")) == id:
			return not u.get("dead", false) and not u.get("fled", false) and not u.get("shieldOff", false) and float(_z0(u.get("shp"))) >= 1.0
	return false


func _at_fx(at: float, f: Callable) -> void:
	var gen := _gen
	var audio_gen := _audio_gen
	var guarded := func() -> void:
		if _stale(gen) or audio_gen != _audio_gen:
			return
		f.call()
	if gfx != null and gfx.has_method("later"):
		gfx.later(float(gfx.now) + maxf(at, 0.0), guarded)
	else:
		get_tree().create_timer(maxf(at, 0.001), false).timeout.connect(guarded)


# Issue 1211: one hit lands. Its HP and shield drop, its number rises (one running total per volley for shield, one for
# hull, so a broadside reads as a count, not a pile), and the hit that empties the shield breaks it there and then.
func _land_hit(t_id, h: Dictionary, k: int, land: Dictionary) -> void:
	if _volley_display_current(land):
		_apply_hit(h, int(land["regen_unlocks"]) == int(regen_unlocks.get(t_id, 0)))
		for g in land.get("section_downs", {}).get(k, []):
			_plate_section_down(str(g["unit"]), str(g["section"]))
	land["left"] = int(land.get("left", 0)) - 1
	if bool(land.get("ended", false)) and int(land["left"]) <= 0:
		_aim_off(land)
	if bool(land["numbers"]) and views.has(t_id):
		land["sh"] = float(land["sh"]) + float(h["shield"])
		land["hull"] = float(land["hull"]) + float(h["hull"])
		if float(h["shield"]) > 0:
			land["sh_f"] = _float_tally(land.get("sh_f"), t_id, _shield_text(land), Color("#92b8e8"), FLOAT_LANE_SHIELD,
				not bool(land.get("broke", false)))
		if bool(h["crit"]):
			land["crit"] = true
		if float(h["hull"]) > 0 or bool(h["crit"]):
			# one hull label per volley: a critical reads in it ("Critical −8 hull"); a critical the armour absorbed shows
			# "Critical" there, and a later hull hit rewrites that same label (Artoo, PR 1256: never two critical labels)
			var txt := "−%d hull" % int(land["hull"]) if float(land["hull"]) > 0 else ""
			if bool(land["crit"]):
				txt = ("Critical " + txt).strip_edges()
			land["hull_f"] = _float_tally(land.get("hull_f"), t_id, txt, Color("#ffd27a") if bool(land["crit"]) else Color("#ffad3b"), 0,
				not bool(land["crit"]))
	if k == int(land["break_k"]):
		_shield_downs(land)


# A float that counts: the first hit makes it, later hits rewrite it and keep it up a little longer.
# quiet (issue 4032, Ryan's pick 2B): a plain running total settles just above the ship and holds still (full contrast,
# RULEBOOK 9.4); a turning point (Shields down, Critical) still rises.
func _float_tally(f, id, text: String, col: Color, dy: float, quiet := false):
	var live: bool = f is Dictionary and is_instance_valid((f as Dictionary)["lbl"]) and not ((f as Dictionary)["lbl"] as Node).is_queued_for_deletion()
	var shield_break := text.begins_with("Shields down")
	text = float_words(_ov.float_text_mode, text)
	if text == "":
		return f if live else null
	if live:
		var lbl: Label = f["lbl"]
		hud.style_float(lbl, text, col, _side(id) == "player", shield_break)
		f["end"] = maxf(float(f.get("end", 1.6)), float(f["t"]) + 1.2)
		if bool(f.get("quiet", false)) and not quiet:
			f["rise_from"] = f["t"]   # it rises on from where it settled
		f["quiet"] = quiet
		return f
	_float(id, text, col, dy)
	if floats.is_empty():
		return null
	if shield_break and hud is HUD:
		hud.style_float(floats[-1]["lbl"], text, col, _side(id) == "player", true)
	floats[-1]["quiet"] = quiet
	return floats[-1]


func _shield_text(land: Dictionary) -> String:
	return ("Shields down\n−%d shield" if bool(land.get("broke", false)) else "−%d shield") % int(land["sh"])


# A paced volley can still have effects in flight after sync has published its final damage.
func _volley_display_current(land: Dictionary) -> bool:
	return not land.has("display") or is_same(disp.get(land["t_id"]), land["display"])


# The volley's shield breaks (each shield_down event once): the shield shatters, "Shields down" and the break sound.
func _shield_downs(land: Dictionary) -> void:
	if bool(land.get("downs_played", false)):
		return
	land["downs_played"] = true
	var current := _volley_display_current(land)
	for g in land["downs"]:
		if current:
			_display_shields_down(str(g["unit"]))
		var sf = land.get("sh_f")
		if str(g["unit"]) == str(land.get("t_id", "")) and sf is Dictionary and is_instance_valid((sf as Dictionary)["lbl"]):
			# one label, two lines: "Shields down" over the volley's shield count, never a second label on top of it
			land["broke"] = true
			land["sh_f"] = _float_tally(sf, g["unit"], _shield_text(land), Color("#9fe2ff"), FLOAT_LANE_SHIELD)
		else:
			_float(g["unit"], "Shields down", Color("#9fe2ff"), FLOAT_LANE_SHIELD)
		sfx.shield(_pos(g["unit"]), true, str(VU.get(g["unit"], {}).get("fac", "")), float(land.get("break_weight", 0.0)), -1.0,
			_unit_fx_band(VU.get(g["unit"], {})))
		if gfx != null and gfx.has_method("shield_break"):
			# issue 1239 (F2.1): the failure closes where the breaking shot struck (the quadrant's middle without one)
			var pts: Array = land.get("pts", [])
			var bk := int(land["break_k"])
			var lp: Vector3 = pts[bk] if str(g["unit"]) == str(land.get("t_id", "")) and bk >= 0 and bk < pts.size() else Vector3.INF
			gfx.shield_break(str(g["unit"]), int(g["quad"]), lp)
		elif land["tsv"] != null:
			fx.shield(land["tsv"], float(land["L"]), int(g["quad"]), land["shield_col"], 0.0, true)


# Issue 1211 + R570 (issue 3350): mark who is being shot.
# When the player fires on an enemy, mark the enemy ONLY with its hex highlight and authored angular corner brackets
# (zero circle/ring nodes drawn anywhere on fire). Enemy volleys keep issue 1211's aim record.
func _aim_on(a_id, t_id, land: Dictionary) -> void:
	if bot or showcase or str(a_id) == str(t_id):
		return
	var a_side := str(VU.get(a_id, {}).get("side", ""))
	if a_side == "player":
		if not _fire_aim.is_empty():
			_aim_off(_fire_aim["land"])
		_fire_aim = {"a": str(a_id), "t": str(t_id), "land": land}
		for sv in views.values():
			if is_instance_valid(sv):
				if sv.ring != null:
					sv.ring.visible = false
				if sv.marker != null:
					sv.marker.visible = false
				if sv.critical_mark != null:
					sv.critical_mark.visible = false
		if board != null and is_instance_valid(board) and board.fills != null and board.rings != null:
			_overlay()
		_sync_target_silhouette()
		return
	if a_side != "enemy":
		return
	if not aim.is_empty():
		_aim_off(aim["land"])   # the last volley's tail is still landing: it lets go now
	aim = {"a": str(a_id), "t": str(t_id), "land": land}
	# Issue 3370 run 4 (Astra on PR 3866): incoming fire marks its victim the same way as player fire, with the hex
	# highlight and the angular brackets (_overlay, _ship_plates); no ring on the ship.
	if board != null and is_instance_valid(board) and board.fills != null and board.rings != null:
		_overlay()
	_sync_target_silhouette()


# Only the volley that set the marker clears it (an earlier volley's late hit on the same ship leaves it alone).
func _aim_off(land: Dictionary) -> void:
	if not _fire_aim.is_empty() and is_same(_fire_aim.get("land"), land):
		_fire_aim = {}
		if board != null and is_instance_valid(board) and board.fills != null and board.rings != null:
			_overlay()
		if is_instance_valid(cam):
			_board_marks(api != null and api.phase == "player" and not busy and not ended)
		_sync_target_silhouette()
		return
	if aim.is_empty() or not is_same(aim.get("land"), land):
		return
	var t_id = aim["t"]
	aim = {}
	if views.has(t_id):
		views[t_id].set_selected(str(t_id) == sel and not _cinematic_mode and api != null and api.phase == "player", EMBER_3D)
	_sync_target_silhouette()




func _armor_glance_hit(h: Dictionary) -> bool: return WEAPON_FX.armor_glance({"hull": float(h["hull"]) if h.get("hull") != null else 0.0, "armorFraction": float(h["armorFraction"]) if h.get("armorFraction") != null else 0.0, "killed": _jt(h.get("killed"))})
func _acid_break_bite(afac: String, tfac: String, wid: String, tier: WeaponWeight.Severity, p: Vector3) -> void:
	var bite: String = str(sfx.weapon_variant("hit_acid", afac, wid)) if sfx != null and sfx.has_method("weapon_variant") else ""
	if not bite.is_empty(): sfx.play("hit_acid", {"pos": p, "variant": bite, "gain": 0.5, "weight": WeaponWeight.hit(WeaponWeight.fire(wid), tier), "body_fac": tfac, "impact_volley": sfx._impact_volley("hit_acid", p), "impact_kill": false})

func _schedule_impact(t_id, h: Dictionary, delay: float, L: float, shield_col: Color, fam: String, k := -1, land := {}, afac := "", wid := "") -> void:
	var tfac := str(VU.get(t_id, {}).get("fac", ""))
	var tier := _sound_hit_tier(h)
	var gen := _gen   # Duet on PR 3079: a hit timed in a battle that has ended (the kept stage moved on) lands nowhere
	get_tree().create_timer(maxf(delay, 0.001), false).timeout.connect(func() -> void:
		if _stale(gen):
			return
		if land.is_empty():
			_apply_hit(h)
		else:
			_land_hit(t_id, h, k, land)
		var sv = views.get(t_id)
		if sv == null:
			return
		var p: Vector3 = sv.visual_position() + Vector3(randf_range(-0.3, 0.3) * L, 1.0, randf_range(-0.12, 0.12) * L)
		var clean_break := not land.is_empty() and k == int(land.get("break_k", -1)) and (land.get("downs", []) as Array).any(func(g: Dictionary) -> bool: return str(g.get("unit", "")) == str(t_id))
		if tier == WeaponWeight.Severity.GRAZE:
			sfx.armor_glance(fam, tfac, p, _at_fx, afac, wid)
		elif float(h["shield"]) > 0 and float(h["hull"]) <= 0 and tier != WeaponWeight.Severity.KILL and not _armor_glance_hit(h):
			fx.shield(sv, L, int(h["quad"]), shield_col)
			_flash(p, 4.0 + L * 0.25, shield_col, 0.25, 0.0, false)
			if clean_break: _acid_break_bite(afac, tfac, wid, tier, p)
			else: sfx.impact(fam, tfac, p, tier, _at_fx, afac, wid, true)
		else:
			_flash(p, 5.0 + L * 0.3 + (8.0 if fam == "torp" else 0.0), Color(1.0, 0.62, 0.3), 0.3)
			sfx.impact(fam, tfac, p, tier, _at_fx, afac, wid))


func _apply_hit(h: Dictionary, show_regen_lock := true) -> void:
	var t_id = h.get("target")
	if t_id == null or not disp.has(t_id):
		return
	var d: Dictionary = disp[t_id]
	if show_regen_lock and bool(h.get("regenLock", false)):
		_show_regen_lock(t_id, true)
	d["hp"] = maxf(0.0, float(d["hp"]) - float(h["hull"]))
	_sync_critical_hull(t_id)
	# The event carries the real remaining pool, including routing loss or an immediate refill.
	if h.has("shieldFraction"):
		d["shp"] = float(h["shieldFraction"]) * float(VU.get(t_id, {}).get("shMax", 0.0))
	if h.has("sectionFraction") and _plate_state.has(t_id):
		var i: int = ShipSections.KEYS.find(h.get("section"))
		var data: Dictionary = _plate_state[t_id]
		var parts: Array[Dictionary] = data["sections"].duplicate()
		if i >= 0 and i < parts.size():
			var part := parts[i].duplicate()
			part["fraction"] = float(h["sectionFraction"])
			parts[i] = part
			data["sections"] = parts
	var q := int(h.get("quad", 0))
	if d["sh"] is Array and q < (d["sh"] as Array).size():
		d["sh"][q] = maxf(0.0, float(d["sh"][q]) - float(h["shield"]))
	if is_instance_valid(hud) and hud is HUD:
		hud.update_enemy_turn_hull(str(t_id), d["hp"], d.get("shp", 0.0))


func _display_shields_down(id: String) -> void:
	var d: Dictionary = disp.get(id, {})
	if d.get("sh") is Array:
		d["shp"] = 0.0
		(d["sh"] as Array).fill(0)   # An empty shared pool drops every side at once.
		if is_instance_valid(hud) and hud is HUD:
			hud.update_enemy_turn_hull(id, d["hp"], 0.0)


func _plate_section_down(id: String, key: String) -> void:
	if gfx != null and gfx.has_method("section_break"):
		gfx.section_break(id, key)   # issue 4032: the break shows on the 3D ship, on that hull third
	if not _plate_state.has(id):
		return
	var i: int = ShipSections.KEYS.find(key)
	var data: Dictionary = _plate_state[id]
	var parts: Array[Dictionary] = data["sections"].duplicate()
	if i < 0 or i >= parts.size():
		return
	parts[i] = ShipSections.read(VU[id], key)[i]
	data["sections"] = parts
	if key == "mid" and data["shield_max"] > 0.0:
		data["generator_lost"] = true
		_display_shields_down(id)


func _show_regen_lock(id: String, active: bool) -> void:
	disp[id]["regenLock"] = active
	if gfx != null and gfx.has_method("ship"):
		var ship = gfx.ship(id)
		if ship != null:
			ship.set_regen_lock(active)


static func _standalone_hit_breaks_shield(events: Array, i: int) -> bool:
	var target = events[i].get("target")
	# Rules emit the break after the hit, with any section loss and its callouts in between.
	for j in range(i + 1, events.size()):
		var e: Dictionary = events[j]
		if e["t"] == "shield_down":
			return e.get("unit") == target
		if not volley_note(e, target) and not (e["t"] == "section_down" and e.get("unit") == target):
			break
	return false


func _sound_hit_tier(h: Dictionary) -> WeaponWeight.Severity:
	var safe := {
		"hull": float(h["hull"]) if h.get("hull") != null else 0.0,
		"shield": float(h["shield"]) if h.get("shield") != null else 0.0,
		"crit": _jt(h.get("crit")),
		"killed": _jt(h.get("killed")),
		"armorFraction": float(h["armorFraction"]) if h.get("armorFraction") != null else 0.0,
	}
	return WeaponWeight.severity(safe, WEAPON_FX.armor_glance(safe), _fatal_hit_stamps.has(h.get("hit_stamp")))


static func _has_chained_fire(evs: Array, start_idx: int, attacker_id: String) -> bool:
	for k in range(start_idx, evs.size()):
		var ev: Dictionary = evs[k]
		var kind := str(ev.get("t", ""))
		if kind == "fire":
			return str(ev.get("unit", "")) == attacker_id
		if kind in ["activation", "move", "round", "side", "death", "ram", "blink", "end"]:
			return false
	return false


static func _heal_label(source: String, amt: float) -> String:
	var n := int(round(amt))
	match source:
		"hull_regen", "eclipse_regen", "spore_regen":
			return "Regen +%d hull" % n
		"reclaim":
			return "Reclaim +%d hull" % n
		"regrow", "m3_regrow":
			return "Regrow +%d hull" % n
		"feed", "feast":
			return "Harvest +%d hull" % n
		"damcon", "brood_repair", "m3_repay":
			return "Repair +%d hull" % n
		"restore", "tide_end":
			return "Restore +%d hull" % n
		"frenzy":
			return "Frenzy +%d hull" % n
		"martyr":
			return "Martyr +%d hull" % n
		_:
			return "+%d hull" % n


static func _status_tag(kind: String) -> Array:
	match kind:
		"fire", "burning":
			return ["Fire", Color("#f08a4b")]
		"acid":
			return ["Acid", Color("#c8e04a")]
		"ion":
			return ["Ion", Color("#9fd4ff")]
		"shred":
			return ["Shred", Color("#ff9f5a")]
		"pyre":
			return ["Pyre", Color("#ff6a3a")]
		"marked":
			return ["Marked", Color("#ffb23e")]
		_:
			return [kind.capitalize(), Color("#e6dcc8")] if not kind.is_empty() else []


# Issue 4183: the ship drawn on this hex right now, or null. Either hex of a two-hex hull counts. It reads the drawn ships,
# not the rules view, because a batch plays its events after the rules have finished with them.
func _ship_on_hex(q: int, r: int) -> ShipView:
	var at: Vector3 = board.hex_world(q, r)
	var reach: float = board.hex_world(1, 0).distance_to(board.hex_world(0, 0)) * 0.3
	var found: ShipView = null
	for id in views:
		var sv = views[id]
		if not is_instance_valid(sv) or not (sv as ShipView).visible:
			continue
		var stern: Vector3 = (sv as ShipView).position
		var bow: Vector3 = stern + (sv as ShipView).basis * ((sv as ShipView).foot_shift * 2.0)
		if minf(Vector2(stern.x - at.x, stern.z - at.z).length(), Vector2(bow.x - at.x, bow.z - at.z).length()) > reach:
			continue
		if not (sv as ShipView).dead:
			return sv
		found = sv   # the ship going up on this hex, when nothing live shares it
	return found


# Where a blast from `from` lands on a ship: its shield or plating on that side (fx_weapons.facing_point).
func _blast_seat(id: String, from: Vector3) -> Vector3:
	var p: Vector3 = gfx.facing_point(id, from) if gfx != null and gfx.has_method("facing_point") else Vector3.INF
	return p if p.is_finite() else _pos(id)


# The Nova goes off over the hex it was aimed at, at the height of the ship there (or the nearest one in its blast), so it
# never bursts under a raised hull. With nobody near it keeps the old 2 units over the board.
func _nova_point(q: int, r: int) -> Vector3:
	var p: Vector3 = board.hex_world(q, r, 2.0)
	var sv := _ship_on_hex(q, r)
	if sv == null:
		var near: float = board.hex_world(1, 0).distance_to(board.hex_world(0, 0)) * 1.3
		for id in views:
			var other = views[id]
			if not is_instance_valid(other) or other.dead or not other.visible:
				continue
			var v: Vector3 = other.visual_position()
			var d := Vector2(v.x - p.x, v.z - p.z).length()
			if d < near:
				near = d
				sv = other
	if sv != null:
		p.y = sv.visual_position().y
	return p


func _aoe_origin_world(e: Dictionary) -> Vector3:
	var orig: Variant = e.get("origin")
	if orig is Dictionary and orig.has("q") and orig.has("r") and is_instance_valid(board):
		var sv := _ship_on_hex(int(orig["q"]), int(orig["r"]))
		return sv.visual_position() if sv != null else board.hex_world(int(orig["q"]), int(orig["r"]), 1.6)
	if orig is Vector3:
		return orig
	var uid := str(e.get("unit", ""))
	if not uid.is_empty() and is_instance_valid(views.get(uid)):
		return _pos(uid)
	return Vector3.ZERO


# Whether the rules marked this hit as the one that kills its target.
func _hit_kills(h: Dictionary) -> bool:
	return bool(h.get("killed", false)) or _fatal_hit_stamps.has(h.get("hit_stamp"))


func _volley_kills_target(t_id: String, hits: Array, shield_short: Dictionary) -> bool:
	if hits.is_empty() and shield_short.is_empty():
		return false
	var hull_dmg := 0.0
	var has_stamp := false
	for h in hits:
		if not (h is Dictionary):
			continue
		if bool(h.get("killed", false)):
			return true
		if h.get("hit_stamp") != null:
			has_stamp = true
			if _fatal_hit_stamps.has(h["hit_stamp"]):
				return true
		hull_dmg += float(h["hull"]) if h.get("hull") != null else 0.0
	if not shield_short.is_empty():
		if bool(shield_short.get("killed", false)):
			return true
		if shield_short.get("hit_stamp") != null:
			has_stamp = true
			if _fatal_hit_stamps.has(shield_short["hit_stamp"]):
				return true
		hull_dmg += float(shield_short["hull"]) if shield_short.get("hull") != null else 0.0
	# Unstamped synthetic events only: check whether this volley's own hull damage drops running HP to <= 0.
	if not has_stamp and dying.has(t_id) and hull_dmg > 0.0 and disp.has(t_id):
		return hull_dmg >= float(disp[t_id].get("hp", INF))
	return false


func _is_unit_dead_for_callout(uid: String, _batch_view := {}) -> bool:
	if uid.is_empty():
		return true
	if _batch_dead.has(uid):
		return true
	if disp.has(uid) and float(disp[uid].get("hp", 1.0)) <= 0.0:
		return true
	var sv = views.get(uid)
	if is_instance_valid(sv) and bool(sv.dead):
		return true
	var vu: Dictionary = VU.get(uid, {})
	if bool(vu.get("dead", false)):
		return true
	return false


static func _legacy_float_category(text: String) -> String:
	match text.strip_edges():
		"Risen", "Reassembled", "Rebuilding":
			return "revive"
		"Last stand", "Unbreakable", "Restarts", "Folded":
			return "death_save"
		"Reflected":
			return "reflect"
		"Coolant burn":
			return "self_burn"
	return ""


# Suppress duplicate bare legacy rules floats emitted for the same unit and structured event.
static func _structured_echoes(evs: Array, i: int) -> Array[int]:
	var out: Array[int] = []
	var ev: Dictionary = evs[i]
	var kind := str(ev.get("t", ""))
	var uid := str(ev.get("unit", ""))
	if uid.is_empty():
		return out
	var want_texts: Array[String] = []
	match kind:
		"heal":
			var src := str(ev.get("source", ""))
			if src in ["regrow", "reclaim"]:
				var amt := int(round(float(ev["amount"]) if ev.get("amount") != null else 0.0))
				want_texts.append("+%d hull" % amt)
		"reflect":
			want_texts.append("Reflected")
		"self_burn":
			var src := str(ev.get("source", ""))
			if src == "coolant":
				want_texts.append("Coolant burn")
			elif src == "burn_stays":
				var amt := int(round(float(ev["hull"]) if ev.get("hull") != null else 0.0))
				want_texts.append("Acid −%d" % amt)
		"death_save":
			want_texts = ["Last stand", "Unbreakable", "Restarts", "Rebuilding", "Reassembled", "Folded"]
	if want_texts.is_empty():
		return out
	var lo := i - 1
	while lo >= 0:
		var g: Dictionary = evs[lo]
		var gk := str(g.get("t", ""))
		if gk in ["activation", "round", "side", "end"]:
			break
		if gk == "float" and str(g.get("unit", "")) == uid and str(g.get("text", "")) in want_texts:
			out.append(lo)
		lo -= 1
	for k in range(i + 1, mini(evs.size(), i + 4)):
		var g: Dictionary = evs[k]
		var gk := str(g.get("t", ""))
		if gk in ["activation", "round", "side", "end"]:
			break
		if gk == "float" and str(g.get("unit", "")) == uid and str(g.get("text", "")) in want_texts:
			out.append(k)
	return out


func _standalone_hit_impact(h: Dictionary, breaking: bool) -> void:
	var t_id = h["target"]
	var sv = views.get(t_id)
	if sv == null:
		return
	var p: Vector3 = sv.visual_position()
	var fac := str(VU.get(t_id, {}).get("fac", "meridian"))
	var src_fac := str(VU.get(h.get("unit"), {}).get("fac", fac))
	var hull_dmg := float(h["hull"]) if h.get("hull") != null else 0.0
	var sh_dmg := float(h["shield"]) if h.get("shield") != null else 0.0
	var hull_hit := hull_dmg > 0.0 or bool(h.get("killed", false))
	var absorbed := bool(h.get("absorbed", false))
	if gfx != null and gfx.has_method("standalone_hit"):
		var from := _pos(h.get("unit")) if is_instance_valid(views.get(h.get("unit"))) else Vector3.INF
		var hit_fx := h.duplicate()
		hit_fx["fatal"] = _fatal_hit_stamps.has(h.get("hit_stamp"))   # issue 2436: the same KILL tier as the sound
		hit_fx["hull"] = hull_dmg
		hit_fx["shield"] = sh_dmg
		if hit_fx.get("crit") == null:
			hit_fx["crit"] = false
		if hit_fx.get("armorFraction") == null:
			hit_fx["armorFraction"] = 0.0
		if hit_fx.get("shieldFraction") == null:
			hit_fx["shieldFraction"] = -1.0
		if not hit_fx.has("faction") or str(hit_fx.get("faction", "")).is_empty():
			hit_fx["faction"] = src_fac
		if hit_fx.get("aoe") is Dictionary:
			hit_fx.erase("aoe")
		var contact = gfx.standalone_hit(str(t_id), hit_fx, from, breaking)
		if hull_hit and dying.has(str(t_id)):
			_remember_death_hit(h, str(h.get("weapon", "")), contact)
			# Issue 4382: this hit is the one that kills, so a lance's wreck is cut along it, not along an earlier shot.
			if contact is Vector3 and _hit_kills(h) and _batch_death_causes.get(str(t_id), "") == "cut" and gfx.has_method("prestart_lethal_cut"):
				var toward: Vector3 = contact - gfx.ship(str(t_id)).xf().affine_inverse() * from if from.is_finite() else Vector3.ZERO
				gfx.prestart_lethal_cut(str(t_id), "cut", contact, toward.normalized())
	elif hull_hit:
		_flash(p + Vector3(0, 1.5, 0), 6.0 + sv.L * 0.3, FLOOK.of(fac).damage_glow, 0.3)
	var tier := _sound_hit_tier(h)
	var wid := str(h.get("weapon", ""))
	var fx_look := str(h.get("fx_look", ""))
	var fam := "ion" if (bool(h.get("regenLock", false)) or fx_look == "ion" or wid == "ion") else "shell"
	if fx_look in ["torp", "star", "rockets"] or wid in ["torp", "htorp", "startorp"]:
		fam = "torp"
	elif fx_look in ["lance", "pulsar", "doom", "nlance"] or wid in ["lance", "pulsar", "doom", "nlance"]:
		fam = "lance"
	if tier == WeaponWeight.Severity.GRAZE:
		sfx.armor_glance(fam, fac, p, _at_fx, src_fac, wid)
	elif hull_hit or sh_dmg > 0.0 or absorbed:
		sfx.impact(fam, fac, p, tier, _at_fx, src_fac, wid, not hull_hit)


# Issue 521 (audit item 7; R193, Ryan's pick "Hold and slow", which replaces the Board's R123): the cut-in for a kill
# holds until just after the actual core flash and the slow-motion beat plays
# at the flash (fx.gd kill_slowmo, R73). A key or a click lets both go; under reduce motion the beat is off and the hold
# keeps only its tail (kill_tail), which grows with the ship. A small hull holds through its break and a short tail, with no
# beat (issue 4471, R73). Hurried (Enter or Space) or with no core flash, the old 1.6 s at the battle's pace stays.
const KILL_AFTER := 0.35      # seconds the cut-in stays on the wreck after the flash (and after the beat, when it plays)
const KILL_WET_AFTER := 0.80       # a small Chorus hull gives at 0.35 s, before the camera has arrived
const KILL_CRUISER_AFTER := 0.60   # past the first secondaries
const KILL_CAPITAL_AFTER := 2.5   # R466: let the capital wreck part and settle in frame
const KILL_FLAGSHIP_AFTER := 3.2
# Issue 4256: how long the kill camera waits on a core that is late because its cut is not ready. Effect seconds past the
# planned core, and a game-clock ceiling on the whole wait (the death's own cold-cut wall can run 5 s plus a 2 s grace).
const KILL_CORE_LATE := 1.5
const KILL_CORE_WAIT_MAX := 4.0
var kill_core_capped := 0     # issue 4256: kill holds let go because a core ran late (checks read it)
var kill_cut_skipped_cold := 0 # issue 4382: kill cut-ins not taken because the wreck had no cut to break on (checks read it)
var move_aim := {}            # issue 1581: unit id -> its next volley's target, slot, weapon id and shots (Burn and fire)
var shot_at := {}             # issue 1581: unit id -> effect-clock time of its last volley's first muzzle (captures read it)
var reduce_motion := false    # settings key reduce_motion (ui_spec.md 7.6; the switch sits in Settings and this menu)
var kill_hold_until := -1.0   # game_t when the kill cut-in lets go; -1 when none holds
var _kill_hold_n := 0
var _death_dof := false
var _battle_lens: CompositorEffect
var _lens_well := false
var _lens_shock := false
var _shock_deaths := {}
const SHOCKWAVE_S := 0.62


func _reset_battle_lens() -> void:
	_shock_deaths.clear()
	if _battle_lens != null:
		_battle_lens.set_lenses(Vector4.ZERO, 0.0, Vector4.ZERO)


func _track_capital_shockwave(id: String, center: Vector3, length: float) -> void:
	if not _lens_shock or reduce_motion or reduce_flashing:
		return
	var ship = gfx.ship(id)
	if ship != null and (ship.death_core_pending or gfx.death_core_at(id) >= 0.0):
		_shock_deaths[id] = [center, length]


func _step_battle_lens() -> void:
	if retiring or warming:
		return
	var well := Vector4.ZERO
	var well_depth := 0.0
	if _lens_well and is_instance_valid(world) and world.well_position() != Vector3.INF:
		var center: Vector3 = world.well_position()
		well = BattleLens.project_lens(cam, center, 2.0 * world.well_radius(), -1.0)
		var depth: float = -(cam.get_camera_transform().affine_inverse() * center).z
		well_depth = clampf(cam.near * (cam.far - depth) / (maxf(depth, cam.near) * (cam.far - cam.near)), 0.0, 1.0)
	var shock := Vector4.ZERO
	var newest := -INF
	for id in _shock_deaths.keys():
		var ship = gfx.ship(id)
		if ship != null and ship.death_core_pending:
			continue
		var core: float = gfx.death_core_at(id)
		var age: float = (gfx.now - core) / SHOCKWAVE_S
		if core < 0.0 or age >= 1.0 or reduce_motion or reduce_flashing:
			_shock_deaths.erase(id)
		elif age >= 0.0 and core >= newest:
			newest = core
			var source: Array = _shock_deaths[id]
			# Issue 4183: the ring opens from the seam or core that went off and rides its piece, not from the death's start
			var blast: Vector3 = gfx.death_core_point(id) if gfx.has_method("death_core_point") else Vector3.INF
			if blast.is_finite():
				source[0] = blast
			shock = BattleLens.project_lens(cam, source[0], float(source[1]) * lerpf(0.3, 1.6, age), age)
	_battle_lens.set_lenses(well, well_depth, shock)


func _cut_blockers(target_id) -> Array:
	var blockers := []
	for other in views:
		var ov = views[other]
		if other != target_id and is_instance_valid(ov) and not ov.dead and ov.visible:
			blockers.append([ov.visual_position(), ov.L])
	return blockers


# Issue 4765 (BURN7-LOCK-1, Q1): how long the cut-in stays on this wreck after its core. A flagship comes first: one of
# cruiser size has the "cruiser" death tier.
static func kill_tail(ship) -> float:
	if ship.flagship:
		return KILL_FLAGSHIP_AFTER
	match str(ship.death_tier):
		"capital": return KILL_CAPITAL_AFTER
		"cruiser": return KILL_CRUISER_AFTER
	return KILL_WET_AFTER if str(ship.faction) == "chorus" else KILL_AFTER


# Keep the kill hold and slow beat. Avoid a quarter blocked by another ship.
func _kill_frame(id, by = null, group: Array[Dictionary] = []) -> bool:
	if not kill_cam:
		return false
	var sv = views.get(id)
	if sv == null:
		return false
	if not cam_director.request_kill_boss(game_t, str(id)):
		return false
	if not cine_saved.is_empty():
		# PT9 note 001: the killing shot's cut is still up. It ends here, and the camera goes straight on to the wreck.
		# cine_saved keeps the board pose from before the shot, so the kill hold returns there.
		cam_director.last_shot_cut_end = game_t
		_routine_shot_cut = ""
		recording_cue.emit("cut_end", "")
	var pose: Dictionary = cam.impact_cut(sv.visual_position(), sv.L, _unit_is_capital(id), _cut_blockers(id), reduce_motion, sv.cur_yaw)
	if not group.is_empty():
		# Bias the frame to the focus hull, but pull back enough to keep the other deaths in view.
		var center: Vector3 = pose["t"]
		var others: Array[ShipView] = []
		for e in group:
			var other: ShipView = views.get(e["unit"])
			if is_instance_valid(other) and other != sv:
				center += other.visual_position()
				others.append(other)
		if not others.is_empty():
			center = (center / (others.size() + 1)).lerp(sv.visual_position(), 0.25)
			others.append(sv)
			var extent := 0.0
			for other in others:
				extent = maxf(extent, center.distance_to(other.visual_position()) + other.L * 0.6)
			var aspect := get_viewport().get_visible_rect().size.aspect()
			var edge := tan(deg_to_rad(cam.fov) * 0.5) * minf(aspect, 1.0) * 0.8
			pose["t"] = center
			pose["r"] = maxf(float(pose["r"]), extent / sin(atan(edge)))
	_cut_plate_attacker = str(by) if by != null else ""
	_cut_plate_target = str(id)
	_cine_enter(pose, true)
	if group.is_empty() and _death_dof and not reduce_motion and float(pose["r"]) < CamRig.DOF_CLOSE_LIMIT:
		cam.set_close_dof(true, float(sv.L))
	return true


func _kill_hold(core_id := "", group_ids: Array[String] = []) -> void:
	var hold := 1.6 * speed
	_kill_hold_n += 1
	var n := _kill_hold_n
	if core_id != "" and not skip:
		var dying_ship = gfx.ship(core_id)
		var focus_has_core: bool = dying_ship != null and dying_ship.death_core_pending
		if focus_has_core or _group_core_pending(group_ids):
			# Wait on the FX clock, including any cut delay, then keep the same real-time tail. Issue 4256 (Playtest 7
			# note 008: the camera zoomed in on a Glasswright and paused a few seconds): the wait is capped. It lets go
			# KILL_CORE_LATE effect seconds past the latest planned core, and never holds past KILL_CORE_WAIT_MAX.
			kill_hold_until = game_t + KILL_CORE_WAIT_MAX
			var late_at := _kill_core_late_at(core_id if focus_has_core else "", group_ids)
			# Issue 4256 (Astra review): the focus core is tracked on its own. When only a group peer's cut stalls past
			# the cap, the focus flash has already played, so its slow beat and tail still run from when it fired.
			var focus_fired_t := -INF
			var peer_capped := false
			# read now: the focus wreck's effects ship can be retired while a stalled peer still holds the camera
			var tail := kill_tail(dying_ship) if focus_has_core else KILL_AFTER
			if focus_has_core and dying_ship.death_big and not reduce_motion:
				tail += float(gfx.DEATH_SLOW_S)   # only a big hull has the slow beat (R73)
			while is_inside_tree() and n == _kill_hold_n and (
					(focus_has_core and gfx.ship(core_id) == dying_ship and dying_ship.death_core_pending) or _group_core_pending(group_ids)):
				if focus_has_core and not is_finite(focus_fired_t) and gfx.ship(core_id) == dying_ship and not dying_ship.death_core_pending \
						and gfx.death_core_at(core_id) >= 0.0:
					focus_fired_t = game_t
				if game_t >= kill_hold_until or float(gfx.now) >= late_at:
					kill_core_capped += 1
					if is_finite(focus_fired_t):
						peer_capped = true
						break
					# A cold or stale cut on the focus: the camera comes back now and the death plays on in the open
					_kill_let_go()
					return
				await get_tree().process_frame
			if not is_inside_tree() or n != _kill_hold_n:
				return
			if focus_has_core:
				if not is_finite(focus_fired_t) and (gfx.ship(core_id) != dying_ship or gfx.death_core_at(core_id) < 0.0):
					_kill_let_go()
					return
				hold = tail
				if peer_capped:
					# the hold ends where the focus tail would have, not a full tail after the stalled peer's cap
					hold = maxf(hold - (game_t - focus_fired_t), 0.0)
	kill_hold_until = game_t + hold
	var gen := _gen   # Duet on PR 3079: a hold from a battle the kept stage has left never lets go of the next one's
	get_tree().create_timer(hold, false).timeout.connect(func() -> void:
		if n == _kill_hold_n and not _stale(gen):
			_kill_let_go())


# Issue 4256: the effect-clock time past which the kill camera stops waiting on a late core: KILL_CORE_LATE after the
# latest planned core among the focus ship and the group. INF when no death has a planned split (the game_t cap holds).
func _kill_core_late_at(core_id: String, group_ids: Array[String]) -> float:
	var latest := -INF
	var ids: Array[String] = group_ids.duplicate()
	if core_id != "" and core_id not in ids:
		ids.append(core_id)
	for id in ids:
		var ship = gfx.ship(id)
		if ship == null or not ship.death_core_pending:
			continue
		latest = maxf(latest, planned_core_at(ship))
	return latest + KILL_CORE_LATE if is_finite(latest) else INF


# The effect-clock time a dying ship's core was planned to go off: its split plus its timeline's core delay.
static func planned_core_at(ship) -> float:
	if ship == null or not ship.has_meta("death_split"):
		return INF
	var tl = ship.get_meta("death_timeline", null)
	return float(ship.get_meta("death_split", INF)) + (float(tl.core_delay) if tl != null else 0.0)


func _group_core_pending(ids: Array[String]) -> bool:
	for id in ids:
		var ship = gfx.ship(id)
		if ship != null and ship.death_core_pending:
			return true
	return false


func _kill_let_go(restore_pose := true) -> void:
	kill_hold_until = -1.0
	_kill_hold_n += 1
	_cine_release(true, restore_pose)


# A skip returns to the board. Manual camera motion takes the view from here.
func _kill_skip(restore_pose := true) -> void:
	_clear_rev_buffer()
	if kill_hold_until < 0.0:
		return
	if gfx != null and gfx.has_method("skip_death_slowmo"):
		gfx.skip_death_slowmo()
	_kill_let_go(restore_pose)


# Mark both ships involved in a ram for the matching death effect.
# ships of that action. A death of a marked ship takes the mark only when the death's killer ("by") is one of those two.
# A new turn (activation, round, tick, command, order) ends every mark; any other action ends the marks of the ships that
# act in it, so a ram both ships survived cannot colour a later kill by one of them. Actions by other ships (a Rolling
# Fire shot or a Brood Tithe wing that the kill itself sets off before its death event: Codex review of PR 1666) leave
# the marks alone. Returns dying unit id -> "ram".
const VIEW_CAUSE_TURN := ["activation", "round", "tick", "command", "order"]
static func view_causes(evs: Array) -> Dictionary:
	var marks := {}   # unit id -> [look, [the two ships]]
	var out := {}
	for e in evs:
		var kind := str(e.get("t", ""))
		var who := str(e.get("unit", ""))
		if kind in VIEW_CAUSE_TURN:
			marks.clear()
		elif kind in VIEW_CAUSE_ACTIONS:
			for id in marks.keys():
				if who in (marks[id][1] as Array):
					marks.erase(id)
		var pair := [who, str(e.get("target", ""))]
		if kind == "ram":
			marks[pair[1]] = ["ram", pair]
			marks[pair[0]] = ["ram_prow", pair]   # the rammer: its crush is at its own prow
		elif kind == "death" and marks.has(who):
			var m: Array = marks[who]
			var by := str(e.get("by", "")) if e.get("by") != null else ""
			if by == "" or by in (m[1] as Array):
				out[who] = m[0]
			marks.erase(who)
	return out


# A ram uses its own death look for a big impact.
func view_cause(cause: String, id: String) -> String:
	var v := str(_view_cause.get(id, ""))
	_view_cause.erase(id)
	if v.begins_with("ram") and cause == "big":
		if v == "ram_prow" and gfx != null and gfx.has_method("ship"):
			var fs = gfx.ship(id)
			if fs != null: fs.set_meta("death_ram_prow", true)   # fx_death_beats._ram puts the crush at the prow
		return "ram"
	return cause


# The same answer as view_cause for a death still to come, without spending its mark (issue 4382).
func view_cause_peek(cause: String, id: String) -> String:
	return "ram" if cause == "big" and str(_view_cause.get(id, "")).begins_with("ram") else cause


const DEATH_STAGGER_S := 0.22
const DEATH_STAGGER_SPAN_S := 0.66
const DEATH_MIN_STAGGER_S := 0.14


func _death_group_focus(group: Array[Dictionary]) -> Dictionary:
	var focus := {}
	var best := -INF
	var best_flag := false
	for e in group:
		var id: String = e["unit"]
		var sv: ShipView = views.get(id)
		if not is_instance_valid(sv):
			continue
		var flag := bool(VU.get(id, {}).get("flagship", false))
		if not flag and _side(id) == "player" and api != null and api.has_method("unit"):
			var raw = api.unit(id)
			flag = raw is Dictionary and _jt(raw.get("pflag"))
		if (flag and not best_flag) or (flag == best_flag and sv.L > best):
			focus = e
			best = sv.L
			best_flag = flag
	return focus


func _play_death_group(group: Array[Dictionary], batch_view: Dictionary) -> void:
	var gen := _gen
	var focus := _death_group_focus(group)
	var focus_id := str(focus.get("unit", ""))
	var cined := _open_kill_cut(focus, group)
	if cined:
		# Let the skip key release the cut even before the focus hull's tell has started. Issue 4256: a finite mark (the
		# stagger span and the core wait ceiling); _kill_hold sets the real one once every tell has started.
		kill_hold_until = game_t + DEATH_STAGGER_SPAN_S + KILL_CORE_WAIT_MAX
	var hold_n := _kill_hold_n
	var ids: Array[String] = []
	# Start the tells in event order, not at the same instant. Each retains its own core timing
	# and goes through the regular flash booking (including the hero reserve and soft fallback).
	var stagger := minf(DEATH_STAGGER_S, DEATH_STAGGER_SPAN_S / (group.size() - 1))
	var group_t := 0.0
	var prev_us := Time.get_ticks_usec()
	var ready_at := 0.0
	var next_at := 0.0
	for i in group.size():
		if _stale(gen) or quitting or not is_inside_tree():
			return
		if i > 0:
			# A late frame can shorten the next gap, but cannot start two tells on the same frame.
			var at := maxf(i * stagger, next_at)
			while not _stale(gen) and not quitting and is_inside_tree():
				var wait_tree := get_tree()
				if wait_tree == null:
					return
				await wait_tree.process_frame
				if _stale(gen) or quitting or not is_inside_tree():
					return
				var tree := get_tree()
				if tree == null:
					return
				var now_us := Time.get_ticks_usec()
				if not tree.paused:
					group_t += float(maxi(0, now_us - prev_us)) / 1000000.0
				prev_us = now_us
				if not tree.paused and group_t >= at:
					break
			if _stale(gen) or quitting or not is_inside_tree():
				return
		var e := group[i]
		var id: String = e["unit"]
		ids.append(id)
		_voice_event(e)
		_comms_kill(e, batch_view)
		_deaths_left = maxi(_deaths_left - 1, 0)
		var slow := id == focus_id and (not cined or hold_n == _kill_hold_n)
		var launch_us := Time.get_ticks_usec()
		if _stale(gen) or quitting or not is_inside_tree():
			return
		var launch_tree := get_tree()
		if launch_tree == null:
			return
		if not launch_tree.paused:
			group_t += float(maxi(0, launch_us - prev_us)) / 1000000.0
		prev_us = launch_us
		next_at = group_t + minf(DEATH_MIN_STAGGER_S, stagger)
		ready_at = maxf(ready_at, group_t + _start_death(e, batch_view, slow))
		if wrecked.has(id):
			_lay_wreck(id)
	if cined and hold_n == _kill_hold_n:
		if gfx != null and gfx.has_method("death"):
			_kill_hold(focus_id, ids)
		else:
			_kill_hold()
	while not _stale(gen) and not quitting and is_inside_tree():
		var tree := get_tree()
		if tree == null:
			return
		var now_us := Time.get_ticks_usec()
		if not tree.paused:
			group_t += float(maxi(0, now_us - prev_us)) / 1000000.0
		prev_us = now_us
		if not tree.paused and group_t >= ready_at and not (cined and _kill_cut_holding()):
			break
		await tree.process_frame
		if _stale(gen) or quitting or not is_inside_tree():
			return


# Issue 4554 (RULEBOOK 6.6): a cruiser, capital or flagship that dies on the open board, with no kill cut-in, holds the turn
# until it has come apart. The next ship used to act while the hull was still whole: a capital opens 2.0 s after it dies and
# its core goes off 0.28 s later, and the turn went on after 0.8 to 1.6 s. A small hull keeps its brisk beat, a hulk that
# never breaks holds nothing, and a hurry (Enter, Space or End ship) ends it. A late cut is capped as the kill cut-in's is.
const BIG_BREAK_READ_S := 0.15   # effect seconds after the core
func _hold_big_break(group: Array[Dictionary]) -> void:
	if _kill_cut_opened or gfx == null or not gfx.has_method("death_core_at") or (bot and not _taking_shots) or args.has("bot-runs"):
		return
	var ids: Array[String] = []
	for e in group:
		var id := str(e["unit"])
		var sv = views.get(id)
		if is_instance_valid(sv) and not bool(VU.get(id, {}).get("squadron", false)) and death_reads_big(gfx, id, VU.get(id, {}), sv.L):
			ids.append(id)
	if ids.is_empty():
		return
	var gen := _gen
	var late_at := _kill_core_late_at("", ids)
	var waited_ms := 0
	var prev_ms := Time.get_ticks_msec()
	while not skip and not quitting and waited_ms < int(KILL_CORE_WAIT_MAX * 1000.0):
		var pending := _group_core_pending(ids)
		var read_at := -INF
		for id in ids:
			read_at = maxf(read_at, float(gfx.death_core_at(id)) + BIG_BREAK_READ_S)
		if (float(gfx.now) >= late_at) if pending else (float(gfx.now) >= read_at):
			return
		await get_tree().process_frame
		if _stale(gen) or not is_inside_tree():
			return
		var now_ms := Time.get_ticks_msec()
		if not get_tree().paused:
			waited_ms += maxi(0, now_ms - prev_ms)
		prev_ms = now_ms


var _kill_cut_opened := false   # whether the death playing now got a kill cut-in, which keeps its own hold (_kill_hold)


func _open_kill_cut(e: Dictionary, group: Array[Dictionary] = []) -> bool:
	_kill_cut_opened = false
	if kill_hold_until >= 0.0:
		return false
	var id = e.get("unit")
	if id != null and is_instance_valid(views.get(id)) and _cine_wants("kill", e.get("by"), id):
		if not _kill_cut_ready(id):
			kill_cut_skipped_cold += 1
		elif _kill_frame(id, e.get("by"), group):
			recording_cue.emit("cut_start", "kill: %s" % _name(id))
			_kill_cut_opened = true
			return true
	if not cine_saved.is_empty():
		_cine_release()   # the killing shot left its cut up for a kill cut that is not coming
	return false


# Issue 4382 (Playtest 8 note 009): a hull with nothing cut yet holds whole for seconds, so the camera would come in,
# wait and leave before anything broke. That kill plays on the board instead.
func _kill_cut_ready(id) -> bool:
	return gfx == null or not gfx.has_method("kill_cut_ready") or gfx.kill_cut_ready(str(id))


# Whether the shot cut on screen now can pass straight to its target's kill cut. Not once the player has taken the camera
# or skipped the shot: cine_saved is empty then.
func _kill_cut_follows(by, id) -> bool:
	return not cine_saved.is_empty() and is_instance_valid(views.get(id)) and _cine_wants("kill", by, id) and _kill_cut_ready(id)


# Issue 4382: the battle's own end never cuts a kill hold short. The last kill is the one worth watching.
func _kill_cut_holding() -> bool:
	return kill_hold_until >= 0.0 and not quitting


func _remember_death_hit(hit: Dictionary, weapon: String, contact: Variant) -> void:
	if float(hit["hull"]) <= 0.0:
		return
	var data := {"weapon": weapon, "by": hit.get("unit"), "contact": contact}
	_death_hits[str(hit["target"])] = data
	if hit.get("hit_stamp") != null:
		_death_hits[hit["hit_stamp"]] = data


func _play_death(e: Dictionary, batch_view := {}) -> void:
	var gen := _gen
	_deaths_left = maxi(_deaths_left - 1, 0)
	var cined := _open_kill_cut(e)
	var hold := _start_death(e, batch_view, true)
	if cined:
		_kill_hold(str(e["unit"]) if gfx != null and gfx.has_method("death") else "")
	if hold > 0.0:
		await get_tree().create_timer(hold, false).timeout
	# A single death keeps its original handoff. A group waits only after all its tells start.
	while not _stale(gen) and cined and _kill_cut_holding():
		await get_tree().process_frame


func _start_death(e: Dictionary, batch_view: Dictionary, slow: bool) -> float:
	var id = e["unit"]
	var sv = views.get(id)
	var cause := view_cause(str(e.get("cause", "blast")), str(id))
	var friend := _side(id) == "player"
	var sq := bool(VU.get(id, {}).get("squadron", false))
	_log("%s %s." % [_name(id), "is shot down" if sq else "is destroyed"], "e" if friend else "p")
	if sv == null:
		return 0.0
	_batch_dead[str(id)] = true
	if disp.has(id):
		disp[id]["hp"] = 0.0
	_sync_critical_hull(id)
	var L: float = sv.L
	var p: Vector3 = sv.visual_position() + Vector3(0, 2, 0)
	var big := death_reads_big(gfx, str(id), VU.get(id, {}), L)
	if gfx != null and gfx.has_method("death"):
		if "kill_slowmo" in gfx:
			gfx.kill_slowmo = slow and not reduce_motion
		if bool(e.get("pd_craft", false)):
			gfx.pd_flak(str(e["by"]), sv.hull.global_position if is_instance_valid(sv.hull) else sv.global_position)
		# A stamped death only takes its own contact. An unstamped no-weapon death cannot borrow the last hit.
		var hit: Dictionary = {}
		var weapon = e.get("weapon")
		var stamp = e.get("hit_stamp")
		if stamp != null:
			hit = _death_hits.get(stamp, {})
		elif weapon != null and weapon != "" and e.get("by") != null:
			hit = _death_hits.get(str(id), {})
		var kill := {"weapon": weapon if weapon != null else hit.get("weapon", ""), "by": e.get("by", hit.get("by")),
			"contact": e.get("contact", hit.get("contact"))}
		var t: float = float(gfx.death(str(id), cause, kill))
		# Fx also checks this switch when the core actually goes off. Only the focus ship
		# armed its slow beat at death start, but later starts must not disable that beat.
		if "kill_slowmo" in gfx:
			gfx.kill_slowmo = not reduce_motion
		var unit: Dictionary = VU.get(id, {})
		if not skip and _unit_is_capital(id) and cause not in ["dark", "hulk"]:
			_track_capital_shockwave(str(id), p, L)
		if skip and gfx.has_method("hurry_death"):
			gfx.hurry_death()
		death_audio.fx = gfx
		death_audio.watch(str(id), p)
		var sound_ship = gfx.ship(str(id)) if gfx.has_method("ship") else null
		if sound_ship != null and sv is ShipView:
			sv.ram_death_rebound(sound_ship)
		# Issue 4746: the score lifts once per capital. A staged death lifts it on its core flash (death_audio.gd). A burnt-out
		# hulk has no core, so it lifts here. The ship's own mark decides, not the cause: a Chorus hull that burns out ruptures.
		var staged: bool = sound_ship != null and not bool(sound_ship.get_meta("death_hulk", false))
		if not staged and (bool(unit.get("flagship", false)) or (sound_ship != null and sound_ship.death_tier == "capital")):
			_music_accent("capital_death")
		sv.start_board_mark_death_fade(game_t)
		sv.dead = true
		_retire_dead_plate(str(id), sv)
		if gfx.has_method("ship"):
			var ship = gfx.ship(str(id))
			if ship != null and t > 0.0:
				var keep_fx: bool = not sq and (wrecked.has(id) or _death_can_rise(id, unit, batch_view))
				gfx.later(float(gfx.now) + t, _retire_death_view.bind(str(id), gfx, ship, keep_fx))
		# a death is a key moment: it follows the pace only gently (half its hold at most on the enemy's turn, a quarter on
		# hurry) and a big hull always gets 0.8 s; G4's effect plays on either way
		var pk := clampf(speed, 0.25 if skip else 0.5, 1.0)
		var floor_k := clampf(speed / 0.35, 0.35, 1.0)   # under the round budget a big hull's hold shrinks too
		# Issue 1238: the last death of a batch keeps its whole beat. The group takes the max, not the sum.
		var hold := (0.8 if big else 0.3) * floor_k
		if _deaths_left == 0:
			hold = maxf(hold, t * 0.6 * minf(pk, floor_k))
		return hold
	_flash(p, 14.0 + L * 1.6, Color(1.0, 0.65, 0.3), 0.9)
	_flash(p + Vector3(L * 0.25, 1, 0), 8.0 + L * 0.8, Color(1.0, 0.85, 0.6), 0.5, 0.15 * speed)
	_flash(p - Vector3(L * 0.25, 0, 1), 8.0 + L * 0.8, Color(1.0, 0.5, 0.2), 0.6, 0.3 * speed)
	# The fallback has no staged run. Dark/hulk outcomes still never get a boom.
	if not sq and _unit_is_capital(id):
		_music_accent("capital_death")
	if cause in ["dark", "hulk"]:
		sfx.play("hulk_vent", {"pos": p, "variant": str(VU.get(id, {}).get("fac", ""))})
	else:
		var unit: Dictionary = VU.get(id, {})
		var cls := str(unit.get("cls", ""))
		var large := bool(unit.get("flagship", false)) or HT.fx_band(cls, L) in ["cruiser", "capital"]
		var burst := "boom_l" if large else ("boom_m" if cls == "Destroyer" else "boom_s")
		var opts := {"pos": p, "variant": str(unit.get("fac", ""))}
		sfx.play("pop" if sq else burst, opts)
		if large and not sq:
			sfx.play("bass_drop", opts)
			sfx.play("wreck", opts.merged({"delay": 0.7}))
	sv.die(wrecked.has(id))
	_retire_dead_plate(str(id), sv)
	var dk := _enemy_pace_k() if not friend else 1.0
	var hold := (0.68 if not sq else 0.25) * maxf(0.4, dk) * speed
	var gen := _gen
	get_tree().create_timer(hold, false).timeout.connect(func() -> void:
		if not _stale(gen) and is_instance_valid(sv) and sv.dead and not wrecked.has(id):
			_park_dead_view(sv))
	return hold


# Issue 4256 (roadmap 4255 item 1): whether a death gets the big hull's hold. It was the drawn length (L >= 14), so a
# small-death frigate drawn long held the camera like a cruiser, and a short cruiser with the big staged death did not.
# The effects' own class rule decides now (fx_ship.gd death_big: flagship, or a cruiser or capital band), with the same
# class band from the size table when there is no effects ship.
static func death_reads_big(fx, id: String, unit: Dictionary, length: float) -> bool:
	var ship = fx.ship(id) if fx != null and fx.has_method("ship") else null
	if ship != null:
		return bool(ship.death_big)
	return bool(unit.get("flagship", false)) or HT.fx_band(str(unit.get("cls", "")), length) in ["cruiser", "capital"]


func _death_can_rise(id: String, unit: Dictionary, batch_view: Dictionary) -> bool:
	if unit.get("fac") != "eclipse":
		return false
	# VU still holds the preceding view while a batch plays. Only the batch's view may know this kill scheduled a rise.
	for row in batch_view.get("units", []):
		if row["id"] == id:
			return row.get("rising") != null
	return unit.get("rising") != null


func _retire_dead_plate(id: String, sv: ShipView) -> void:
	if not cine_saved.is_empty() and id == _cut_plate_target:
		return   # R458: keep the killed target through the hold, not past the return to the board.
	if hud != null and not sv.has_meta("plate_off"):
		hud.remove_plate(id)
		_plate_proj_cache.erase(id)
		sv.set_meta("plate_off", true)


func _park_dead_view(sv: ShipView) -> void:
	if sv.is_processing():
		sv.set_meta("death_view_parked", true)
		sv.set_process(false)
	# Removing a ship clears its FX clock, which hands detailed wings back to their own _process.
	if not sv.squad_kind.is_empty() and is_instance_valid(sv.hull):
		sv.hull.set_process(false)


func _retire_death_view(id: String, effects, ship, keep_fx: bool) -> void:
	var sv: ShipView = views.get(id)
	if gfx != effects or not is_instance_valid(sv) or not sv.dead or effects.ship(id) != ship:
		return
	# The nominal death time can come before a cold cut, a late core or the last visible or audible tail.
	# Removing the ship waits for its hull damage worker on the main thread; the round 2 proof (issue 1843) froze 2 to
	# 4.5 s there, so a pending rebuild defers the retire like the other tails.
	if not ship.death_fx_done or ship.death_core_pending or _death_view_has_tail(sv) or (not keep_fx and (_death_audio_pending(ship) or ship.damage_pending())):
		effects.later(float(effects.now) + 0.1, _retire_death_view.bind(id, effects, ship, keep_fx))
		return
	if not keep_fx:
		effects.remove_ship(id)
	_park_dead_view(sv)


func _death_audio_pending(ship) -> bool:
	for cue in death_audio.deaths:
		if cue.ship == ship:
			return true
	return false


func _death_view_has_tail(sv: ShipView) -> bool:
	if not sv.puffs.is_empty():
		return true
	if not sv.squad_kind.is_empty():
		for trail in sv.hull.trails:
			if trail.hist.size() >= 2:
				return true
	return false


# ---------------------------------------------------------------- end of battle

# The end banner's [ships of yours lost, enemy ships destroyed]. Issue 1481: wings are not ships (the campaign card
# skips them too), and a ship that fled is not lost.
static func end_tally(view: Dictionary) -> Array:
	var lost := 0
	var killed := 0
	for u in view.get("units", []):
		if u["dead"] and not u["fled"] and not u.get("squadron", false):
			if u["side"] == "player":
				lost += 1
			else:
				killed += 1
	return [lost, killed]

var _result_sound_gen := -1
var _pending_banner_gen := -1   # Keep the turn label through the initial 500 ms too, before the skippable hold.
const FINAL_EXPLOSION_WAIT_MS := 3000
# Issue 4382 (Playtest 8 note 009, the victory banner landed over the flagship still in one piece): the banner waits for the
# last hulls to break, and for a capital or flagship to part for a beat after its core. Real unpaused milliseconds at most.
const FINAL_DEATH_VISUAL_WAIT_MS := 4500
const FINAL_CAPITAL_SETTLE_S := 1.15   # effect seconds after the core
var _final_visual_hold := false        # true while the banner waits; a key or a click clears it
const STATION_LAST_BLAST_S := 0.44     # fx_death.gd station_fall: its third blast, after the fall begins
var _station_fell_at := -1.0           # effect clock when the defended station began to fall; -1 when it still stands


# One end sound (issue 1448): the music's fanfare, or the synth sting only when the music cannot play one (music off,
# volume at zero or no track). Both used to start in the same moment. Returns which one played: "music" or "sting".
func _end_sound(win: bool, carry := false) -> String:
	if is_instance_valid(music) and (music.victory(boss_fight) if win else music.defeat()):
		return "music"
	if carry:
		# The fallback uses the tactical bus, but its player must outlive this battle too.
		sfx.sting(win, music if is_instance_valid(music) else get_tree().root)
	else:
		sfx.sting(win)
	return "sting"


func _final_explosion_pending() -> bool:
	# The fracture can still be in flight when the rules reach a result. Once the
	# core cues have started, wait only for the explosions, not the wreck bed.
	for death in death_audio.deaths:
		if float(death.split) < 0.0 or not bool(death.bass):
			return true
	return sfx.explosion_pending()


func _end_sound_after_explosion(win: bool, gen: int) -> void:
	# The fracture worker or FX clock may never report a split. The result sound still gets its turn.
	var elapsed_ms := 0
	var prev_ms := Time.get_ticks_msec()
	while not _stale(gen) and not quitting and is_inside_tree() and elapsed_ms < FINAL_EXPLOSION_WAIT_MS and _final_explosion_pending():
		var wait_tree := get_tree()
		if wait_tree == null:
			return
		await wait_tree.process_frame
		if _stale(gen) or quitting or not is_inside_tree():
			return
		var tree := get_tree()
		if tree == null:
			return
		var now_ms := Time.get_ticks_msec()
		if not tree.paused:
			elapsed_ms += maxi(0, now_ms - prev_ms)
		prev_ms = now_ms
	if _stale(gen) or quitting or not is_inside_tree():
		return
	_play_result_sound(win, gen)


func _final_dead_ships() -> Array:
	var out: Array = []
	if gfx == null or not gfx.has_method("ship") or not gfx.has_method("wreck_settled"):
		return out
	for id in views:
		var ship = gfx.ship(str(id))
		if ship != null and ship.dead and not ship.squadron and not ship.gone:
			out.append(ship)
	return out


# A destroyed hull that is still whole, or that has split with its core still to go off.
func _final_death_visual_pending() -> bool:
	for ship in _final_dead_ships():
		if not gfx.wreck_settled(str(ship.id)) or ship.death_core_pending:
			return true
	return false


# A capital or flagship whose core went off a moment ago: its halves are still parting. A kill camera that already stayed
# longer than FINAL_CAPITAL_SETTLE_S leaves nothing to wait for here. Its effects ship may be gone by now
# (_retire_death_view), so this reads the battle's own view and the core time, which both stay.
func _final_death_had_capital() -> bool:
	if gfx == null or not gfx.has_method("death_core_at"):
		return false
	for id in views:
		var sv = views[id]
		if not is_instance_valid(sv) or not sv.dead:
			continue
		var unit: Dictionary = VU.get(id, {})
		if bool(unit.get("flagship", false)) or HT.fx_band(str(unit.get("cls", "")), sv.L) == "capital":
			var core: float = gfx.death_core_at(str(id))
			if core >= 0.0 and float(gfx.now) - core < FINAL_CAPITAL_SETTLE_S:
				return true
	return false


# Issue 4554: a lost station goes up in three blasts. The banner and the top bar's "Battle over" wait for the last one and the
# same settle beat a capital gets.
func _station_falling() -> bool:
	return _station_fell_at >= 0.0 and gfx != null and float(gfx.now) - _station_fell_at < STATION_LAST_BLAST_S + FINAL_CAPITAL_SETTLE_S


func _wait_final_death(gen: int) -> void:
	var waited_ms := 0
	var prev_ms := Time.get_ticks_msec()
	_final_visual_hold = true
	while _final_visual_hold and waited_ms < FINAL_DEATH_VISUAL_WAIT_MS and (_final_death_visual_pending() or _final_death_had_capital() or _station_falling()):
		await get_tree().process_frame
		if _stale(gen) or quitting or not is_inside_tree():
			break
		var now_ms := Time.get_ticks_msec()
		if not get_tree().paused:
			waited_ms += maxi(0, now_ms - prev_ms)
		prev_ms = now_ms
	_final_visual_hold = false


func _play_result_sound(win: bool, gen: int) -> void:
	if _stale(gen) or _result_sound_gen == gen:
		return
	_result_sound_gen = gen
	_end_sound(win, true)


func _end_cause_line() -> String:
	match V.get("endCause", ""):
		"enemy_gone": return "No enemy ships remain in the fight." + _rout_objective_tail()
		"rout": return "Their fleet broke and fled." + _rout_objective_tail()
		"boss", "flagship": return "The enemy flagship is out of the fight."
		"flagship_escaped": return "The flagship escaped, and its escorts withdrew."
		"convoy_broken": return "You stopped enough transports to break the convoy."
		"convoy_escaped": return "Too many transports escaped. The escorts broke off."
		"breakthrough": return "Enough of your ships broke through and jumped clear."
		"breakthrough_short": return "Too few of your ships could still break through."
		"station_held": return "You held the station until the enemy withdrew."
		"station_lost": return "The enemy destroyed the station."
		"relay_held": return "You held the relay for three rounds."
		"relay_lost": return "The enemy secured the relay."
		"fleet_lost":
			var objective = V.get("obj")
			if objective is Dictionary and objective.get("type") == "hold":
				return "Your last ship was destroyed with the relay at %d/3." % int(objective["score"])
			return "Your last ship was destroyed."
	return ""


# Issue 4042 (audit 3878): a Relay or Breakthrough battle won by breaking the enemy fleet says why 1/3 or 0/2 still won.
func _rout_objective_tail() -> String:
	var o = V.get("obj")
	if not o is Dictionary or boss_fight:
		return ""
	match str(o.get("type", "")):
		"hold": return " Breaking their fleet wins even with the relay at %d/3." % int(o.get("score", 0))
		"break": return " Breaking their fleet wins even with %d/%d ships off the far edge." % [int(o.get("out", 0)), int(o.get("need", 0))]
	return ""


func _continue_label(outcome: String) -> String:
	if not in_campaign:
		return "Continue to title"
	match outcome:
		"win": return "Continue to battle rewards"
		"retreat": return "Return to campaign map"
		_: return "Continue to run debrief"


func _end_flow() -> void:
	_clear_rev_buffer()
	_pending_banner_gen = _gen
	ended = true
	_submit_outcome()
	_set_cinematic(false, false)   # issue 4407: the result needs its card, and lights nothing on the board
	_clear_comms()
	inspect = ""
	hud.set_panel({})
	hud.set_target({})
	_pinned_uid = ""
	# Issue 4407: nothing the fight lit stays lit behind the result: the last volley's rings, yours or the enemy's, and the
	# hex and the ship under a pointer that rests there.
	var volley := not _fire_aim.is_empty() or not aim.is_empty()
	_fire_aim = {}
	aim = {}
	_ghost_threat = {}; _rest_threat = {}
	_hud_unpin_target()
	_clear_board_hover()
	if volley and is_instance_valid(board) and board.fills != null and board.rings != null:
		_overlay()   # the hover's own redraw runs only when the pointer was on the board
	_station_fell_at = -1.0
	if board != null:
		board.set_process_unhandled_input(false)
		# Neon 6.9a sweep (Dec 8 2026): the fall lives on the G4 fx (fx.gd station_fall), never on the fx_stub, which has none.
		if gfx != null and gfx.has_method("station_fall") and V.get("endCause") == "station_lost":
			var hex: Dictionary = V.get("obj", {}).get("hex", {})
			if not hex.is_empty():
				var station := board.station_at(board.hex_world(hex.q, hex.r)) as Node3D
				var faction := FLOOK.FALLBACK
				for unit: Dictionary in V.get("units", []):
					if unit.get("side") == "player":
						faction = str(unit.get("fac", FLOOK.FALLBACK))
						break
				if is_instance_valid(station):
					_station_fell_at = float(gfx.now)
				gfx.station_fall(station, faction)
	# issue 1559 item 8: Fight again (the menu) during the victory beat starts a new battle while this one still waits; its
	# end card must not land in the new fight
	var g := _gen
	var outcome: String = api.battle_result()
	var win := outcome == "win"
	var withdrawal := outcome == "retreat"
	var heading := "Withdrawal" if withdrawal else ("Victory" if win else "Defeat")
	if is_instance_valid(music):
		if withdrawal:
			music.calm_retreat()
		else:
			music.hold_intensity()
	await wait(500.0)
	if _stale(g):
		return
	# A station lost with ships still out is settled as a withdrawal, and its fall is seen all the same (issue 4554).
	if gfx != null and (not withdrawal or _station_falling()) and not (bot and not _taking_shots) and not args.has("bot-runs"):
		await _wait_final_death(g)
		if _stale(g):
			return
	_station_fell_at = -1.0   # the hold is over, also when a click or its cap ended it early
	_pending_banner_gen = -1
	if _turn_label != "Battle over":
		_refresh_ui()   # PT9 note 015: the last beat has played, so the top bar says so with the banner
	if not withdrawal:
		_end_sound_after_explosion(win, g)
	hud.banner(heading, Color("#ff8a3a") if win else Color("#ff8a72"), 1.6)
	await get_tree().create_timer(1.2, false).timeout
	if _stale(g):
		return
	var tally := end_tally(V)
	var lost: int = tally[0]
	var killed: int = tally[1]
	result = {"result": outcome, "rounds": int(V["round"]), "killed": killed, "lost": lost, "errors": errors.duplicate(), "secs": Time.get_ticks_msec() / 1000.0 - t_start, "view": V,
		"pipeline_compiles": _pipe_count() - pipe_base if pipe_base >= 0 else -1, "pace": pace_stats()}
	var body := "%d enemy ship%s destroyed, %d of yours lost, in %d round%s." % [killed, "" if killed == 1 else "s", lost, int(V["round"]), "" if int(V["round"]) == 1 else "s"]
	_play_log_out(outcome)
	if args.has("pace-report"):
		# --pace-report (with --bot): the battle's report with the enemy's time per round by event kind, then quit
		_quit_report()
		return
	if (bot and not _taking_shots) or args.has("bot-runs"):
		_finish(result)
		return
	var cause := _end_cause_line()
	if cause != "":
		body = cause + "\n" + body
	if voice != null and not withdrawal:   # story hook: your admiral's last word (or the Hunter's gloat) on the end card
		# issue 4042 (audit 3878): the voice hears the same loss count the card prints, so "0 of yours lost" never sits
		# under a line mourning the dead
		if "end_lost" in voice:
			voice.end_lost = lost
		var vl: String = voice.closing(win)
		if vl != "":
			body += "\n\n" + vl
			recording_cue.emit("voice", vl)
	# issue 4042 (audit 3878): a won end card carries the heading, so the heading banner clears first (no stacked VICTORY).
	# A Withdrawal or Defeat keeps its banner (run_resume_test reads "Withdrawal" from it).
	if win:
		hud.banner("", Color("#ff8a3a"), 0.0)
	# Issue 4302 (A6): a won campaign battle goes straight on to its one prize screen (RULEBOOK 9.13), so the result is a
	# slim strip that moves on by itself once it has been read, never a second VICTORY card to dismiss.
	var brief := in_campaign and win
	hud.set("end_brief", brief)
	hud.show_end(heading, body, win, external, _continue_label(outcome))
	if brief and pause_cb.is_valid():
		_continue_when_read(g, clampf(2.5 + 0.03 * body.length(), 4.5, 7.0))


# Counts only time the strip can be read: an open menu or a paused tree (a playtest note) holds it.
func _continue_when_read(g: int, secs: float) -> void:
	while secs > 0.0:
		await get_tree().process_frame
		if _stale(g) or quitting or not is_inside_tree() or not is_instance_valid(hud) or not is_instance_valid(hud.endcard):
			return
		if not is_instance_valid(hud.menu) and not get_tree().paused:
			secs -= get_process_delta_time()
	_on_action("continue", AUTO_PRESS)


# ---------------------------------------------------------------- selection, overlays, tips

# the rules' read-only UI facts for one ship (G1 ui_info: orders, ram, ability target hexes, every gun against
# every enemy), cached until the picture changes
var _ui_cache := {}


func _ui(id: String) -> Dictionary:
	if id == "" or api == null:
		return {}
	# Rules facts change on moves and turns, even when the log and batch count do not.
	var k := "%s|%d" % [id, api.version]
	if _ui_cache.has(k):
		return _ui_cache[k]   # issue 1433: a published answer needs no rules read, even while a worker runs
	if not _api_join():
		return {}
	if not _ui_cache.has(k):
		if _ui_cache.size() > 16:
			_ui_cache.clear()
		_ui_cache[k] = api.ui_info(id) if api.has_method("ui_info") else {}
	return _ui_cache[k]


func _wtarget(id: String, wi: int, tid: String) -> Dictionary:
	var ui := _ui(id)
	for w in ui.get("weapons", []):
		if int(w["i"]) == wi:
			for t in w["targets"]:
				if t["id"] == tid:
					return t
	return {}


func _vweapon_ready(id: String, wi: int) -> bool:
	var u: Dictionary = VU.get(id, {})
	for w in u.get("weapons", []):
		if int(w["i"]) == wi:
			return bool(w["ready"])
	return false


func _sel_unit() -> Dictionary:
	return VU.get(sel, {})


func _can_act() -> bool:
	return not ending and _ready_for_input()


func _ready_for_input() -> bool:
	return not _rules_halt_shown and not busy and not thinking and not warming and not _threat_busy and not ended and api != null and api.phase == "player"


# Pause settings and a finished threat worker still redraw the deck and reachable hexes.
# Hold orders at dispatch so the board is ready on the first frame after Resume.
func _orders_paused() -> bool:
	return is_inside_tree() and get_tree().paused


func _usable(u: Dictionary) -> bool:
	# ui3d.js canUse: a ship that has not acted, while no other ship is mid-activation
	if u.is_empty() or u["side"] != "player" or u["dead"] or u["activated"] or u.get("squadron", false):
		return false
	for x in V["units"]:
		if x["active"] and x["id"] != u["id"]:
			return false
	return true


func select(id: String, how := "pick") -> void:
	if opening and _opening_live and how == "roster":
		_end_opening()   # explicit fleet-list pick ends the opening beat and brings zoom home
	if id != sel:
		tip_slot = "%s:player:%s" % [str(V.get("round", 1)), id]
		# Issue 4554: the rules send no activation when your next ship comes up (only with its first order),
		# so the turn passes here. Looking at another ship before one acts passes nothing.
		if how == "auto":
			_tip_turn_passed()
	var su: Dictionary = VU.get(id, {})
	if api != null and api.phase == "player" and _usable(su):
		tip_handed = true
		plog.open(su, int(V.get("round", 0)), how)   # a different ship picked before acting closes the last entry as "switched"
	sel = id
	inspect = ""
	armed = -1
	mode = ""
	wing_sel = ""
	cmd_armed_t = -9.0
	_plan_clear()
	_sync_input_state()
	hover_pick.clear()
	if is_instance_valid(hud) and hud.has_method("hide_tip"): hud.hide_tip()
	_clear_queued_inputs("hand-over" if how == "auto" else "switch")
	_update_reach()
	sfx.play("ui_select")
	_refresh_ui()
	_frame_planning()


# A ship picked while the threat worker ran has no hexes yet: they come as soon as the worker is done, before the next click
# or key can look for them. True when they are filled in now.
func _fill_reach() -> bool:
	if sel == "" or not reach_map.is_empty() or not _can_act() or not _usable(_sel_unit()):
		return false
	_update_reach()
	return true


func _update_reach() -> void:
	reach_states = []
	reach_map.clear()
	reach_alt.clear(); _reach_sel = ""; _reach_ver = -1
	var u := _sel_unit()
	if not _can_act() or not _usable(u):
		return
	reach_states = api.reach(sel)
	_reach_sel = sel; _reach_ver = int(api.version)
	_best_facing(u)


# ui3d.js bestFacingReach: on each hex, end on the facing that brings the most ready guns onto an enemy (cheapest on ties)
func _best_facing(u: Dictionary) -> void:
	var ru = api.unit(sel)
	var foes: Array = []
	for t in V["units"]:
		if t["side"] == "enemy" and not t["dead"]:
			foes.append(t["id"])
	var ready: Array = []
	for w in VU[sel]["weapons"]:
		if w["ready"] and w["kind"] != "flak":
			ready.append(int(w["i"]))
	var best := {}
	for st in reach_states:
		var k: String = board.key(st.q, st.r)
		if not reach_alt.has(k):
			reach_alt[k] = []
		reach_alt[k].append(st)
		var n := 0
		var sc := -float(st.cost) * 10.0 - float(st.get("t", 0))
		for wi in ready:
			for tid in foes:
				if api.in_reach(sel, wi, tid, st):
					n += 1
					break
		sc += n * 1000.0
		if not best.has(k) or sc > float(best[k]["sc"]):
			best[k] = {"st": st, "sc": sc, "n": n}
	for k in best:
		var st = best[k]["st"]
		st["guns"] = best[k]["n"]
		st["gunsOf"] = ready.size()
		reach_map[k] = st


# The guns that would fire on t_id: from the ghost when a move is planned (issue 1589), else from where the ship sits. With
# free_only, guns already aimed at another pick in the plan are left out. pick overrides the armed gun ([-1] = all guns).
func _firing_set(t_id: String, free_only := true, pick = null) -> Array:
	var out: Array = []
	if not _api_join():
		return out
	var ru = api.unit(sel)
	var tu = api.unit(t_id)
	if ru == null or tu == null:
		return out
	var arm: int = armed if pick == null else int(pick[0])
	var idx: Array = [arm] if arm >= 0 else range(ru["weapons"].size())
	var taken := {}
	if free_only:
		for a in aims:
			for i in a["guns"]:
				taken[int(i)] = true
	var src = _R().stateView(ru, plan) if plan != null else null
	for i in idx:
		if taken.has(int(i)):
			continue
		if src == null:
			if api.can_fire(sel, i, t_id):
				out.append(i)
		elif _R().canFire(src, ru["weapons"][i], tu):
			out.append(i)
	return out


# The card, shelf and hover use the same shot source, including the stop of a Burn and fire plan.
# R497: how far ahead of its stern hex a ship's footprint centre sits (half a hex for a two-hex ship); 0 for any view that is
# not a ShipView (a check's stand-in node).
func _foot_x(id: String) -> float:
	var v = views.get(id)
	return (v as ShipView).foot_shift.x if v is ShipView else 0.0


func _shot_state(t_id: String) -> Variant:
	return atk["st"] if atk != null and target == t_id else plan


func _red_ring_targets() -> Dictionary:
	var targets := {}
	if not _can_act() or not _usable(_sel_unit()) or mode in ["nova", "blink", "ram"]:
		return targets
	for e in V["units"]:
		var tid := str(e["id"])
		if e["side"] == "enemy" and not e["dead"] and tid != target and not _aimed(tid) and not _wing_due.has(tid):
			var firing := _firing_set(tid)
			if not firing.is_empty():
				targets[tid] = firing
	return targets


# Issue 3111 run 2 (R560): the best ready gun's chance on every enemy a gun can fire at now or from the planned hex, for
# its marker (ship_plate.gd), worked out when the overlay changes, never per frame
var plate_odds := {}
var _v_rev := 0           # bumps whenever V is replaced, so _plan_odds can skip repeat work
var _odds_key := ""
var _odds_last := {}
func _plan_odds() -> void:
	# Artoo on PR 3161: hover redraws the overlay on every crossed hex; reuse the last answer while nothing it reads changed
	var key := "%d|%s|%s|%s|%s|%s|%s|%d" % [_v_rev, str(sel), str(plan), str(atk), str(target), mode, str(aims), armed]
	if key == _odds_key:
		plate_odds = _odds_last.duplicate()
		return
	for e in V["units"]:
		var tid := str(e["id"])
		if e["side"] != "enemy" or e["dead"]: continue
		var set := _shown_set(tid)
		if set.is_empty(): continue
		var pv := _volley_preview(sel, set, tid, _shot_state(tid), _aim_sec(tid))
		var best := -1
		for i in set: best = maxi(best, int((pv.get(i, {}) as Dictionary).get("hit", -1)))
		if best >= 0: plate_odds[tid] = best
	_odds_key = key
	_odds_last = plate_odds.duplicate()


func _red_ring_guns() -> int:
	var guns := {}
	for firing in _red_ring_targets().values():
		for wi in firing:
			guns[wi] = true
	return guns.size()


func _shown_set(t_id: String) -> Array:
	if atk != null and target == t_id:
		var out := []
		for w in _sel_unit().get("weapons", []):
			var i := int(w["i"])
			if w["kind"] != "flak" and w["ready"] and (atk["weapons"] == null or i in atk["weapons"]) and api.in_reach(sel, i, t_id, atk["st"]):
				out.append(i)
		return out
	for a in aims:
		if str(a["tid"]) == t_id:
			return (a["guns"] as Array).duplicate()
	return _firing_set(t_id)


func _attack_move(t_id: String):
	# v51 attack-move (the rules' attack_plan): an enemy your guns can't reach yet; burn to the best hex and fire on the way
	if not _api_join():
		return null
	var weapons = [armed] if armed >= 0 else null
	var am = api.attack_plan(sel, t_id, weapons)
	if am == null:
		return null
	return {"st": am["state"], "n": int(am["guns"]), "of": int(am["of"]), "weapons": weapons}


func _burn_summary() -> String:
	var hexes := 0
	for step in atk["st"]["path"]:
		if not bool(step.get("rot", false)):
			hexes += 1
	return "%d-hex burn: %d of %d guns" % [hexes, int(atk["n"]), int(atk["of"])]


# Issue 4302: the selected ship's guns whose arc misses the pinned enemy, from the ghost when a move is planned (the arc
# tests _cant_fire_reason reads; range is left to the fan's own rim). Empty with no enemy pinned. While a worker owns the
# rules the last answer stands, so the fans never flicker.
var _off_pinned: Array = []


func _guns_off_pinned(id: String) -> Array:
	var foe := _pinned_uid
	if id != sel or foe == "" or str(VU.get(foe, {}).get("side", "")) != "enemy" or VU[foe]["dead"]:
		_off_pinned = []
		return _off_pinned
	if not _api_join():
		return _off_pinned
	var ru = api.unit(id)
	var tu = api.unit(foe)
	if ru == null or tu == null:
		return _off_pinned
	var pose = _shot_state(foe)
	var src = ru if pose == null else _R().stateView(ru, pose)
	_off_pinned = []
	for i in ru["weapons"].size():
		var w = ru["weapons"][i]
		if not (_R().inArc(src, tu, w["arc"]) or _R().chaserArc(src, w, tu)):
			_off_pinned.append(i)
	return _off_pinned


# firing arcs as fans on the board under the selected ship (the game's arc fans): one per ready gun, its range and arc.
# Issue 4242: the fan geometry and the reach-cell outlines are built in battle_arc_fans.gd; the fan nodes, the per-battle
# caches and the shared edge material stay here, on the battle.
var fan_root: Node3D
var fan_for := ""
var fan_key := ""
var fan_focus := -1                # issue 3999: the hovered weapon row whose fan shows alone (-1: none)
var fan_shown: Array = []          # issue 3999: the fans drawn last ({i, dim}; the hovered one adds exact, span, range), for the checks
var _hover_gun := -1               # issue 3999: the deck weapon row under the pointer (hud weapon_hover)
var _fan_edge_mat: StandardMaterial3D   # vertex colours vary by arc, and the material keeps the warm pipeline alive
const ARC_SPAN := ARCS.ARC_SPAN


# Issue 3999: the bearings a hovered gun may fire on (battle_arc_fans.gd focus_span).
static func focus_span(arc: String, kind: String, chaser: bool) -> Array:
	return ARCS.focus_span(arc, kind, chaser)


# Whether this ship's fixed mounts take the Swivel Arc Mounts' wide arc (a read-only rules read).
func _chaser(id: String) -> bool:
	var ru = api.unit(id) if api != null else null
	return ru != null and _R().jt(_R().g(ru.get("fx"), "chaser"))


func _make_warm_fan_edge() -> MeshInstance3D:
	var radius: float = board.HW * 4.0 + 0.5
	var span: Array = ARC_SPAN["F"]
	var edge := _fan_edge(span[0], span[1], radius, Color.WHITE)
	edge.name = "WarmFiringArc"
	edge.scale = Vector3.ONE / radius
	edge.position = to_local(cam.to_global(Vector3(0.0, 0.0, -30.0)))
	return edge


func _fans(id: String, host: Node3D = null) -> void:
	ARCS._fans(self, id, host)


# Issue 1446: the inspected enemy's gun arcs (battle_arc_fans.gd _enemy_fans).
var efan_root: Node3D
var efan_key := ""


func _enemy_fans(id: String) -> void:
	ARCS._enemy_fans(self, id)


static func _ready_next(w: Dictionary) -> bool:
	return ARCS._ready_next(w)


# R497 and issue 3999: the reach-cell outlines (battle_arc_fans.gd), kept per battle: by range for the overview fans, by
# range, footprint and span for a hovered gun's exact sector.
var _reach_edges := {}   # range -> PackedVector2Array of outline edges (end, end, inward normal), fan frame (x, z)
var _reach_memo := {}    # range -> {Vector3(bearing, start x, start z): distance}
var _reach_ckeys := {}   # range -> Array of corner keys, two per outline edge (its start and end)
var _reach_links := {}   # range -> PackedInt32Array: for edge k, [2k] the edge before it on the outline, [2k + 1] the one after


func _focused_edge(rng: int, two: bool, span: Array) -> MeshInstance3D:
	return ARCS._focused_edge(self, rng, two, span)


func _cell_links(rng: Variant, cells: PackedVector2Array) -> PackedInt32Array:
	return ARCS._cell_links(self, rng, cells)


static func _hex_steps(a: Vector2i, b: Vector2i) -> int:
	return ARCS._hex_steps(a, b)


func _fan_edge(a0: float, a1: float, rad: float, col: Color, w := 0.55, alpha := 0.75, keep = null, reach := Callable(), cells := PackedVector2Array()) -> MeshInstance3D:
	return ARCS._fan_edge(self, a0, a1, rad, col, w, alpha, keep, reach, cells)


var _sync_line: MeshInstance3D


func _reset_tactics() -> void:
	if is_instance_valid(_sync_line): _sync_line.hide()
	for id in _plate_state:
		_plate_state[id].sync = 0
		_plate_state[id].pd = 0


func _sync_tether(id: String, shot) -> void:
	if id.is_empty() or not VU.has(id) or VU[id].get("fac") != "meridian" or not board is Node3D: return
	var rules = _R()
	var src = api.unit(id)
	if shot != null: src = rules.stateView(src, shot)
	if not rules.inSync(src): return
	var hub = rules.syncAnchor(src.side)
	if rules.hdist(src, hub) > rules.syncR(src.side): hub = rules.m3Relay(hub)
	if hub == null or hub.id == id: return
	if not is_instance_valid(_sync_line):
		_sync_line = MeshInstance3D.new()
		_sync_line.name = "SyncTether"
		_sync_line.mesh = ImmediateMesh.new()
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = Color(EMBER_3D, 0.55)
		_sync_line.material_override = mat
		_sync_line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		board.add_child(_sync_line)
	var mesh := _sync_line.mesh as ImmediateMesh
	mesh.clear_surfaces()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	mesh.surface_add_vertex(board.hex_world(src.q, src.r, 0.1))
	mesh.surface_add_vertex(board.hex_world(hub.q, hub.r, 0.1))
	mesh.surface_end()
	_sync_line.show()


func _plan_tactics() -> void:
	_reset_tactics()
	var tid := target if target != "" else _inspected_enemy()
	if tid == "" or not _plate_state.has(tid) or sel == "" or not VU.has(sel):
		if plan != null and inspect == "": _sync_tether(sel, plan)
		else: _sync_tether(inspect, null)
		return
	var pose = _shot_state(tid)
	var guns := _shown_set(tid)
	var volley := _volley_preview(sel, guns, tid, pose, _aim_sec(tid))
	var src = api.unit(sel)
	var foe = api.unit(tid)
	var wing := bool(VU[sel].get("squadron", false))
	var incoming := false
	for i in guns:
		var shot: Dictionary = volley.get(i, {})
		if shot.get("folded", false) or shot.get("hit", 0) <= 0: continue
		var gun: Dictionary = src.weapons[i]
		incoming = incoming or wing or gun.k == "torp" or _jt(gun.get("rockets"))
		_plate_state[tid].sync = maxi(_plate_state[tid].sync, roundi(100 * float(shot.get("sync_pct", 0))))
	if incoming and foe.get("intercepts", 0) > 0 and foe.get("m3PdOff") != V.round:
		var attacker = _R().stateView(src, pose) if pose != null else src
		for w in foe.weapons:
			if w.k == "flak" and _z0(w.get("off")) <= 0 and (not wing or _R().hdist(foe, attacker) <= w.r):
				_plate_state[tid].pd = int(foe.intercepts)
				break
	if not guns.is_empty() and VU[sel].get("fac") == "meridian": _sync_tether(sel, pose)
	else: _sync_tether(inspect, null)


func _clear_overlay() -> void:
	_reset_tactics()
	_blast_outline([])
	plate_odds = {}   # Artoo on PR 3161: no stale hit odds on the markers once planning ends
	_ghost_threat = {}; _rest_threat = {}
	_fans("")
	_enemy_fans("")
	board.set_overlay({}, {})
	board.show_blockers([])
	board.set_outline({})
	arrow.visible = false
	path_dots.multimesh.instance_count = 0
	path_line.visible = false
	if ghost != null:
		ghost.visible = false


# Do not read ahead to a new aim or Command while this activation still plays.
func _retire_blast() -> void:
	V["locked_blast"] = {}
	_blast_lock_sig = ""
	_blast_outline([])
	_ghost_threat = {}; _rest_threat = {}
	hud.set_wave_marks({})
	_overlay()
	# The pill and open plan compare their previous dictionaries to decide when to redraw.
	var next_watch := _watch_last.duplicate(true)
	if next_watch.get("kind") == &"cannon": next_watch.clear()
	else: next_watch.erase("cannon")
	_watch_last = next_watch
	hud.set_watch(next_watch)
	if _plan_last.has("threat"):
		var next_plan := _plan_last.duplicate(true)
		next_plan["threat"] = next_watch
		_plan_last = next_plan
		hud.set_plan(next_plan)


func _mark_blast(hexes: Array, fills: Dictionary, rings: Dictionary, styles := {}) -> void:
	for h in hexes:
		var key: String = board.key(h.x, h.y)
		fills[key] = Board.LS.ROLE["blast_fill"]
		rings[key] = Board.LS.ROLE["blast"]
		styles.erase(key)


func _locked_blast() -> Dictionary:
	var shot = V.get("locked_blast")
	if not shot is Dictionary or not ThreatWatch.valid_blast(shot) or V.get("over") or ended: return {}
	var foe: Dictionary = VU.get(shot.shooter, {})
	if foe.get("side") != "enemy" or foe.get("dead", false) or foe.get("fled", false): return {}
	return shot if board.index.is_empty() or board.on_board(int(shot.center.q), int(shot.center.r)) else {}


# Keep the seven base rings. Add an inset center ring with four sight ticks and paired dashes
# only along the outside of the cluster. Build one static band mesh per footprint, below the hulls.
func _blast_outline(hexes: Array) -> void:
	if hexes.is_empty():
		if is_instance_valid(_blast_rim): _blast_rim.hide()
		return
	if not is_instance_valid(_blast_rim) or _blast_rim.is_queued_for_deletion():
		_blast_rim = MeshInstance3D.new()
		_blast_rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_blast_rim.material_override = Board.LS.mark_material(Board.LS.col("blast").lightened(0.45))
		board.add_child(_blast_rim)
		_rim_hexes = []
	_blast_rim.show()
	if hexes == _rim_hexes: return
	_rim_hexes = hexes
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for cell: Vector2i in hexes:
		var c: Vector3 = board.hex_world(cell.x, cell.y, -0.32)
		var center: bool = cell == hexes[0]
		if center:
			for d: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
				Board.LS.mark_band_into(st, c + d * Board.HS * 0.55, c + d * Board.HS * 0.98)
		for i in 6:
			var a := Board._corner(i)
			var b := Board._corner(i + 1)
			if not center and board.world_hex(c + (a + b) * Board.HS) in hexes: continue
			var p := c + a * Board.HS * 0.84
			var q := c + b * Board.HS * 0.84
			if center:
				Board.LS.mark_band_into(st, p, q)
			else:
				Board.LS.mark_band_into(st, p.lerp(q, 0.07), p.lerp(q, 0.39))
				Board.LS.mark_band_into(st, p.lerp(q, 0.61), p.lerp(q, 0.93))
	_blast_rim.mesh = st.commit()


func _overlay() -> void:
	if quitting or board == null or not is_instance_valid(board):
		return
	if _cinematic_mode:
		_clear_overlay()
		board.set_reach({})
		if board.has_method("set_danger"): board.set_danger({})
		return
	if _threat_wanted() and _threat_idle() and not _threat_busy:
		# Start after this UI pass, so its own rule reads do not immediately join the worker.
		_threat_request.call_deferred()
	if board != null and board.has_method("set_danger"):
		board.set_danger(_danger_bands())
	if _threat_busy and _worker_owns_rules():
		return   # issue 1433: keep the last drawing; the publish redraws it (no blank reach area while the map computes)
	var shot := _locked_blast()
	var marked := _blast_hexes(int(shot.center.q), int(shot.center.r)) if not shot.is_empty() else []
	if not _can_act():
		_tip_pulse_hexes.clear()
		_clear_overlay()
		_blast_outline(marked)
		var fire_rings := {}
		# Player fire, else an enemy volley (issue 3370 run 4): same hex highlight on target and shooter.
		var shown_aim: Dictionary = _fire_aim if not _fire_aim.is_empty() else aim
		if not shown_aim.is_empty() and not showcase:
			var ft := str(shown_aim.get("t", ""))
			var fu: Dictionary = VU.get(ft, {})
			if not fu.is_empty() and not bool(fu.get("dead", false)) and (fu.has("foot") or (fu.has("q") and fu.has("r"))):
				for h in fu.get("foot", [fu]):
					fire_rings[board.key(int(h["q"]), int(h["r"]))] = TARGET_ON
			var fa := str(shown_aim.get("a", ""))
			var au: Dictionary = VU.get(fa, {})
			if not au.is_empty() and not bool(au.get("dead", false)) and (au.has("foot") or (au.has("q") and au.has("r"))):
				for h in au.get("foot", [au]):
					fire_rings[board.key(int(h["q"]), int(h["r"]))] = EMBER_3D
		if threat_on or not fire_rings.is_empty() or not marked.is_empty():
			var fire_fills := _threat_fills() if threat_on else {}
			_mark_blast(marked, fire_fills, fire_rings)
			board.set_overlay(fire_fills, fire_rings)
		return
	var fills := {}
	var rings := {}
	var styles := {}
	if threat_on:
		fills = _threat_fills()
	var u := _sel_unit()
	var ability_mode := mode in ["nova", "blink", "ram"] or wing_sel != ""
	if _usable(u) and not ability_mode:
		# F1: every reachable hex blue with a lit edge (style 1); issue 3317: no REACH_RING on move hexes so each draws one crisp rim
		var reach_col := _tip_reach_color()
		for k in reach_map:
			if not fills.has(k):
				fills[k] = reach_col
			styles[k] = 1
		var out := reach_map.duplicate()
		for h in u.get("foot", [u]):
			out[board.key(h.q, h.r)] = true
		board.set_outline(out if reach_map.size() > 0 else {})
		plate_odds = {}
		_tip_pulse_hexes.clear()
		var blast_keys := _blast_key_set(marked)
		var tgt_pulse_fill := _tip_target_fill_color()
		for tid in _red_ring_targets():
			var e: Dictionary = VU[tid]
			for h in e.get("foot", [e]):   # R497: both hexes of a two-hex target
				var ek: String = board.key(int(h["q"]), int(h["r"]))
				rings[ek] = TARGET_RING
				if tgt_pulse_fill.a > 0.0 and not fills.has(ek) and not blast_keys.has(ek):
					fills[ek] = tgt_pulse_fill
					_tip_pulse_hexes.append(ek)
		_plan_odds()
		_plan_tactics()
	else:
		_tip_pulse_hexes.clear()
		_reset_tactics()
		board.set_outline({})
		plate_odds = {}
	if ability_mode:
		for h in _ability_hexes():
			fills[board.key(h["q"], h["r"])] = Color(0.92, 0.92, 1.0, 0.26)
			rings[board.key(h["q"], h["r"])] = Board.LS.ROLE["ability"]
	# issue 1444: the armed ram's run (each hex it crosses) and the ship it hits; the nova shell's 7-hex blast under the
	# hovered target hex, with every friendly ship inside it ringed red
	if mode == "ram" and not u.is_empty():
		var rm = _ui(sel).get("ram")
		if rm is Dictionary:
			for p in rm["path"]:
				for h in _pose_foot(u, p):
					var pk0: String = board.key(h.q, h.r)
					fills[pk0] = Board.LS.ROLE["ram_fill"]
					rings[pk0] = Board.LS.ROLE["ram"]
			var rt: Dictionary = VU.get(rm["target"], {})
			if not rt.is_empty():
				for h in rt.get("foot", [rt]):
					rings[board.key(h.q, h.r)] = Board.LS.ROLE["danger"]
	if mode == "nova" and not u.is_empty():
		var blast := _nova_blast(hover.x, hover.y)
		_mark_blast(blast.hexes, fills, rings)
		for f in blast["friends"]:
			for h in f.get("foot", [f]):
				rings[board.key(h.q, h.r)] = Board.LS.ROLE["danger"]
	# the rehearsed position (a planned move, or the attack-move's stopping hex): the ghost, its path, arcs from there,
	# and orange rings on enemies its guns would reach from there
	var pst = plan if plan != null else (atk["st"] if atk != null else null)
	var mm := path_dots.multimesh
	arrow.visible = false
	mm.instance_count = 0
	path_line.visible = false
	if pst != null and _usable(u):
		for h in _pose_foot(u, pst):
			var pk: String = board.key(h.q, h.r)
			fills[pk] = REACH_HOT
			styles[pk] = 2
		var preview := _path_dots(u, pst)
		_ghost_show(u, pst, preview)
		for e in V["units"]:
			if e["side"] != "enemy" or e["dead"]:
				continue
			if plan != null:
				continue   # issue 1589: a plain plan's red rings come from _firing_set (the guns a click would aim)
			for w in u["weapons"]:
				if atk["weapons"] != null and int(w["i"]) not in atk["weapons"]:
					continue
				if w["ready"] and w["kind"] != "flak" and api.in_reach(sel, int(w["i"]), e["id"], pst):
					for h in e.get("foot", [e]):
						var ek: String = board.key(h.q, h.r)
						if rings.get(ek) != TARGET_RING:
							rings[ek] = TARGET_PLAN
					break
	elif ghost != null:
		ghost.visible = false
	if mode == "ram" and not u.is_empty() and views.has(sel):
		var rm2 = _ui(sel).get("ram")
		if rm2 is Dictionary:
			_path_dots(u, {"path": rm2["path"]}, true, str(rm2["target"]))   # issue 1444: the ram's run as the shared path line
	# H6-B / H7 (R570): mark every targeted, pinned, or planned enemy with its hex highlight + angular corner brackets (no circle or ring).
	if target != "" and VU.has(target) and not VU[target]["dead"]:
		for h in VU[target].get("foot", [VU[target]]):
			rings[board.key(h.q, h.r)] = TARGET_ON
	if _pinned_uid != "" and _pinned_uid != target and VU.has(_pinned_uid) and not VU[_pinned_uid]["dead"] and str(VU[_pinned_uid].get("side", "")) == "enemy":
		for h in VU[_pinned_uid].get("foot", [VU[_pinned_uid]]):
			rings[board.key(h.q, h.r)] = TARGET_ON
	for a in aims:   # issue 1589: every enemy picked in the plan shows the hex highlight
		var at: Dictionary = VU.get(str(a["tid"]), {})
		if not at.is_empty() and not at["dead"]:
			for h in at.get("foot", [at]):
				rings[board.key(h.q, h.r)] = TARGET_ON
	# Issue 3999: hovering a deck weapon row shows that gun's fan (from the ghost when one is planned), arcs on or off.
	_fans(sel if ((arcs_on or _hover_gun >= 0) and _usable(u)) else "", ghost if (pst != null and ghost != null and ghost.visible) else null)
	_enemy_fans(_inspected_enemy() if arcs_on else "")
	var hk: String = board.key(hover.x, hover.y)
	var spot = pst if (pst != null and _usable(u) and not ability_mode) else null
	if not _move_hover_locked() and reach_map.has(hk) and _unit_at(hover.x, hover.y).is_empty() and _usable(u) and not ability_mode and hk != plan_k:
		var st = _hover_state(hk)
		spot = st
		for h in _pose_foot(u, st):
			var pk: String = board.key(h.q, h.r)
			fills[pk] = REACH_HOT
			styles[pk] = 2
		arrow.visible = true
		arrow.position = board.hex_world(st.q, st.r, 0.6)
		arrow.rotation.y = ShipView.yaw_of(st.f)
		if pst == null:
			_path_dots(u, st)
	# Issue 3999 / 5221: hovered move hex first, else planned spot, else selected controllable ship at rest.
	_ghost_threat = _ghost_threat_for(u, spot) if spot != null else {}
	_rest_threat = _rest_threat_for(u) if _ghost_threat.is_empty() and _rest_exposure_ok(u, ability_mode) else {}
	if (not _ghost_threat.is_empty() or not _rest_threat.is_empty()) and not _threat_current(): _threat_request.call_deferred()
	var shot_target := _unit_at(hover.x, hover.y)
	if shot_target.is_empty() and target != "": shot_target = VU.get(target, {})
	if not shot_target.is_empty() and shot_target.get("side") == "enemy":
		var lb := _shot_blockers(shot_target)
		board.show_blockers(lb, api.blocker_area(lb))   # issue 3111 run 2: the whole station or rock area, faintly
	else:
		board.show_blockers([])
	# issue 1446: an inspected enemy you are not aiming at shows every hex its guns can reach next turn, faintly, under
	# whatever else the board shows (the threat map's own bone, at a quarter of its full strength)
	var reach := {}
	if _one_current() and _one_want() != "":
		for k in _threat_one:
			if float(_threat_one[k]) > 0.0:
				reach[k] = true
	board.set_reach(reach)   # an outline round the area, not a fill (PC pictures, Nov 22)
	_blast_outline(marked)
	_mark_blast(marked, fills, rings, styles)
	board.set_overlay(fills, rings, styles)
	board.set_focus(_pos(sel) if sel != "" and views.has(sel) else cam.t)
	_sync_target_silhouette()


func _active_target_silhouette_id() -> String:
	if quitting or retiring or ended or warming or _cinematic_mode or api == null or views.is_empty():
		return ""
	var candidates: Array[String] = []
	if not _fire_aim.is_empty():
		candidates.append(str(_fire_aim.get("t", "")))
	if not aim.is_empty():
		candidates.append(str(aim.get("t", "")))
	if api.phase == "player" and not busy:
		if target != "":
			candidates.append(target)
		if _pinned_uid != "":
			candidates.append(_pinned_uid)
		if _hover_uid != "":
			candidates.append(_hover_uid)
		if not aims.is_empty():
			candidates.append(str(aims[-1].get("tid", "")))
	for uid in candidates:
		if uid.is_empty() or not views.has(uid) or not is_instance_valid(views[uid]):
			continue
		var sv: ShipView = views[uid]
		if sv.dead:
			continue
		var u_info: Dictionary = VU.get(uid, {})
		if not u_info.is_empty() and bool(u_info.get("dead", false)):
			continue
		var is_enemy_volley_target := (not aim.is_empty() and uid == str(aim.get("t", "")))
		if not is_enemy_volley_target and not u_info.is_empty() and str(u_info.get("side", "")) != "enemy":
			continue
		return uid
	return ""


func _clear_target_silhouette() -> void:
	if not _target_sil_uid.is_empty() and views.has(_target_sil_uid) and is_instance_valid(views[_target_sil_uid]):
		views[_target_sil_uid].set_targeted(false)
	_target_sil_uid = ""


func _sync_target_silhouette() -> void:
	var want := _active_target_silhouette_id()
	if want == _target_sil_uid:
		if not want.is_empty() and views.has(want) and is_instance_valid(views[want]):
			var cur: ShipView = views[want]
			if not cur.is_targeted():
				cur.set_targeted(true, Board.LS.col("target"))
		return
	_clear_target_silhouette()
	_target_sil_uid = want
	if not want.is_empty() and views.has(want) and is_instance_valid(views[want]):
		views[want].set_targeted(true, Board.LS.col("target"))


const PATH_LINE_LIFT := 0.35
const PREVIEW_CACHE_SIZE := 16


func _preview_flight(u: Dictionary, path: Array, charge: bool, ram_target := "") -> Dictionary:
	var sv: ShipView = views.get(u["id"])
	if not is_instance_valid(sv) or path.is_empty():
		return {}
	var segments := movement == "segments" and not bool(u.get("squadron", false))
	var data := {}
	if segments:
		var mass := clampf((float(u.get("size", 0.5)) - 0.3) / 0.6, 0.0, 1.0)
		var flip: bool = args.has("flip-burn") and str(u.get("cls", "")) in FLIP_CLASSES
		data = {"steps": FLIGHT._move_segments(self, sv, path, mass, flip), "mass": mass}
	else:
		data = _glide_plan_data(sv, u, path, charge, ram_target)
		data["opts"].erase("ram_gap")   # no live hull references in the preview cache
	# The solver inputs include the actual nearby hull and rock boxes, not just a rules version.
	# A pose, route, Reduce motion or obstacle change can't reuse a stale flight.
	# issue 2471: the live eased rest pose too, since the glide leaves from where the hull is drawn
	var key := [sv.get_instance_id(), sv.position, sv.cur_yaw, sv.band_y, sv.hull_lift, sv.L, sv.tp,
		sv._rest_y, sv._rest_s, sv._rest_k, sv.foot_shift, reduce_motion, segments, data]
	var signature := hash(key)
	var cached: Dictionary = _flight_previews.get(signature, {})
	if cached.get("key") == key:
		return cached
	if not is_instance_valid(_preview_model):
		_preview_model = ShipView.new()
		_preview_model.process_mode = Node.PROCESS_MODE_DISABLED
		add_child(_preview_model, false, Node.INTERNAL_MODE_BACK)
	_preview_model.position = sv.position
	_preview_model.cur_yaw = sv.cur_yaw
	_preview_model.L = sv.L
	_preview_model.band_y = sv.band_y
	_preview_model._rest_y = sv._rest_y
	_preview_model._rest_s = sv._rest_s
	_preview_model._rest_k = sv._rest_k
	_preview_model.foot_shift = sv.foot_shift   # R497: the preview flies the same two-hex drawn centre as playback
	var points := PackedVector3Array()
	var end_band := sv.band_y
	if segments:
		_preview_model.play_moves(data["steps"], 1.0, {"mass": data["mass"]})
		points.append(_preview_model.position)
		for segment in _preview_model.segs:
			if segment["kind"] == "run":
				for i in range(1, 65):
					_preview_model._seg_pose(segment, i / 64.0)
					points.append(_preview_model.position)
	else:
		_preview_model.hull_lift = sv.hull_lift
		_preview_model.tp = sv.tp
		_preview_model.calm = reduce_motion
		_preview_model.prepare_glide(data["steps"], data["unit_s"], data["opts"])
		points = _preview_model.glide_preview()
		end_band = _preview_model.gl_end_band
	for i in points.size():
		points[i] += Vector3.UP * sv.band_y
	if _flight_previews.size() >= PREVIEW_CACHE_SIZE:
		_flight_previews.erase(_flight_previews.keys()[0])
	var opts: Dictionary = data.get("opts", {})
	var preview := {"key": key, "points": points, "end_band": end_band,
		"rest_yaw": float(opts.get("rest_yaw", 0.0)), "rest_shift": opts.get("rest_shift", Vector3.ZERO),
		"rest_scale": float(opts.get("rest_scale", 1.0))}
	_flight_previews[signature] = preview
	return preview


func _path_dots(u: Dictionary, st, charge := false, ram_target := "") -> Dictionary:
	var path: Array = st.path
	if path.is_empty() and int(st.get("rot", 0)) != 0:
		path = [{"q": st.q, "r": st.r, "f": st.f, "rot": true}]
	var preview := _preview_flight(u, path, charge, ram_target)
	if not preview.is_empty():
		if not preview.has("mesh"):
			preview["mesh"] = _path_mesh(preview["points"])
		if path_line.mesh != preview["mesh"]:
			path_line.mesh = preview["mesh"]
		path_line.visible = path_line.mesh != null
	return preview


func _path_mesh(samples: PackedVector3Array) -> ArrayMesh:
	if samples.size() < 2:
		return null
	var side := Vector3.ZERO
	for p in samples:
		side = (p - samples[0]).cross(Vector3.UP).normalized()
		if side != Vector3.ZERO:
			break
	if side == Vector3.ZERO:
		return null  # a pivot has no route line
	var line := SurfaceTool.new()
	line.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in samples.size() - 1:
		var a := samples[i] + Vector3.UP * PATH_LINE_LIFT
		var b := samples[i + 1] + Vector3.UP * PATH_LINE_LIFT
		if a.is_equal_approx(b):
			continue
		# Carry the last width direction through a vertical lift or landing.
		var width_axis := (b - a).cross(Vector3.UP).normalized()
		if width_axis != Vector3.ZERO:
			side = width_axis
		Board.LS.strip_into(line, a, b, side, side, "path", Color(0, 0, 0, -1), true)
		Board.LS.strip_into(line, a, b, -side, -side, "path", Color(0, 0, 0, -1), true)
	return line.commit()

# the planned position: a see-through copy of the ship's own hull standing on the planned hex, facing the planned way.
# Issue 1589 (Ryan's pick 3b): a bright edge, so the plan reads as the ship's stand-in from the battle camera. Issue 2464:
# the edge is drawn by the surface (render/plan_ghost.gd), not a grown shell, so the ghost keeps the hull's own shape.
const PLAN_GHOST := preload("res://render/plan_ghost.gd")
const TERRAIN_WORDS := preload("res://rules/terrain_words.gd")   # issue 2464 (RC10): the one terrain words lookup


func _ghost_show(u: Dictionary, st, preview: Dictionary) -> void:
	var sv: ShipView = views.get(u["id"])
	if sv == null:
		return
	if ghost == null or ghost_for != str(u["id"]) or not is_instance_valid(ghost):
		_ghost_clear()
		ghost = Node3D.new()
		ghost.name = "PlanGhost"
		add_child(ghost)
		ghost_for = str(u["id"])
		if sv.hull != null:
			var h := PLAN_GHOST.copy_hull(sv.hull, PLAN_GHOST.material())
			ghost.add_child(h)
			ghost_hull = h
		# a footprint ring under the ghost: the ghost_ring role on the shared marker law (issue 2464, RC9), the size of the
		# ship's own footprint (ShipView, from hull_table's length), never a copy of the size law
		var ring := MeshInstance3D.new()
		ring.name = "fx_ghost_ring"
		# R497: a two-hex ship's ghost wears the same two-hex footprint as the ship (stern hex at the ghost's root)
		ring.mesh = sv._two_hex_marker(true) if sv.foot_shift.x > 0.0 else Board.LS.mark_ring(sv._footprint_radius() - 0.25, 48)   # the same footprint as the ship's own
		if is_instance_valid(sv.marker): ring.scale = sv.marker.scale
		ring.material_override = Board.LS.mark_material(Board.LS.col("ghost_ring"))
		ring.position = Vector3(sv.foot_shift.x, -0.3, 0.0)
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ghost.add_child(ring)
	ghost.visible = true
	ghost.position = board.hex_world(st.q, st.r)
	ghost.rotation.y = ShipView.yaw_of(st.f)
	if is_instance_valid(ghost_hull):
		var end_band := float(preview.get("end_band", sv.band_y))
		# issue 2471: the ghost stands in the drawn rest pose the hull will settle into at that hex
		var rest := ShipView.rest_xf(float(preview.get("rest_yaw", 0.0)), preview.get("rest_shift", Vector3.ZERO) + sv.foot_shift,
			float(preview.get("rest_scale", 1.0)), sv.hull_lift + end_band)   # R497: a two-hex hull sits forward of its stern hex
		_ghost_pose = rest.translated_local(Vector3.UP * (sv.hull_lift + end_band))
		ghost_hull.transform = rest * Transform3D(sv.hull_basis, sv.hull_base + Vector3.UP * (end_band - sv.band_y))


func _ghost_clear() -> void:
	if ghost != null and is_instance_valid(ghost):
		ghost.queue_free()
	ghost = null
	ghost_hull = null
	ghost_for = ""


func _hover_state(k: String):
	var st = reach_map[k]
	if hover_pick.has(k) and reach_alt.has(k):
		var alts: Array = reach_alt[k]
		st = alts[int(hover_pick[k]) % alts.size()]
	return st


var _threat_cache := {}
var _threat_version := -1
var _threat_pending_version := -1


# ui3d.js computeThreat: for every enemy ship, every hex it can end its move on and every facing there, the guns that bear
# on each hex (range, arc, line of sight); the best end state counts per enemy, summed over enemies. Darker = more damage.
func _threat_fills() -> Dictionary:
	var out := {}
	if not _threat_current():
		return out
	var mx := 1.0
	for k in _threat_cache:
		mx = maxf(mx, float(_threat_cache[k]))
	for k in _threat_cache:
		var f := float(_threat_cache[k]) / mx
		if f > 0.0:
			# issue 271 step 2: bone (Board.THREAT), not red (the Hunter alarm's alone) and not lavender (R174's list)
			out[k] = Color(Board.THREAT, 0.05 + 0.27 * f)
	return out


# Only compute once the displayed view has caught up with the rules. At that point the API's version describes both.
func _threat_idle() -> bool:
	return api != null and not ended and not warming and not busy and not thinking and batches.is_empty() and api.phase == "player"


func _threat_current() -> bool:
	return _threat_version >= 0 and _threat_idle() and _threat_version == int(api.version)


# Issue 1446: the one enemy whose own reach the board shows: the enemy you inspect (clicked, or the one the panel shows)
# while you are not aiming at it. Its map rides the same worker as the threat map (only_id), never the main thread.
var _threat_one := {}
var _threat_one_for := ""
var _threat_one_pending := ""
var _threat_one_ver := -1


func _inspected_enemy() -> String:
	if inspect == "" or not VU.has(inspect) or VU[inspect]["dead"] or VU[inspect]["side"] != "enemy" or bool(VU[inspect].get("squadron", false)):
		return ""
	return inspect


func _one_want() -> String:
	var id := _inspected_enemy()
	return id if (id != "" and target != id and not bot and not showcase and not ended) else ""


func _one_current() -> bool:
	return _threat_one_ver >= 0 and _threat_idle() and _threat_one_ver == int(api.version) and _threat_one_for == _one_want()


func _threat_wanted() -> bool:
	if (threat_on or _danger_shown() or not _ghost_threat.is_empty() or not _rest_threat.is_empty()) and not _threat_current():
		return true
	return _one_want() != "" and not _one_current()


# The damage map and reach counts share the API's versioned result, computed off the main thread.
var _threat_under_cover := false


func _threat_request(under_cover := false) -> void:
	if quitting or retiring or ended or _threat_busy or not _threat_wanted():
		return
	if not (_threat_idle() or (under_cover and warming and api != null and api.phase == "player")):
		return
	if under_cover and _threat_version == int(api.version):
		return   # The exact opening board already has its map.
	_threat_under_cover = under_cover
	_threat_pending_version = int(api.version)
	_threat_gen = _gen
	_threat_busy = true
	if is_instance_valid(hud) and hud.tip != null and hud.tip.visible: hud.hide_tip(); _ptr_stale = true
	if _clock_opening: LoadClock.mark("opening_threat")
	# issue 1446: the fleet map only when an overlay needs it, the one enemy's map only when one is inspected; each has
	# its own version, so inspecting an enemy with both fleet overlays off never pays for every enemy's reach
	var all := (threat_on or _danger_shown() or not _ghost_threat.is_empty() or not _rest_threat.is_empty()) and not _threat_current()
	var one := _one_want() if not _one_current() else ""
	_threat_one_pending = one
	var rules = api
	var out := [{}]
	var tid := WorkerThreadPool.add_task(func() -> void:
		var r: Dictionary = rules.threat_both() if all else {}
		if one != "":
			r["one"] = rules.threat_map(one)
		out[0] = r)
	_threat_out = out
	_threat_tid = tid
	_threat_wait(tid)


# A repeat on the same rules position can take its already computed overlay. Compare the full inputs,
# not a seed or view alone: movement and line of sight also use run modifiers, terrain and board cuts.
var _opening_threat_key := PackedByteArray()
var _opening_threat_ver := -1


func _prepare_opening_threat() -> void:
	if not stage_mode or bot or showcase or title_backdrop or not _threat_wanted() or api.phase != "player":
		return
	var rules = _R()
	_opening_threat_ver = int(api.version)
	_opening_threat_key = var_to_bytes([rules.B, rules.RUN, rules.META, rules.ARENA, rules.CUT, rules.SOLID, rules.TERRAIN_META,
		rules.BW, rules.BH, rules.CX, rules.WELL_RIM, rules.WELL_ASSIST])
	if _opening_threat_key == _stage_opening_threat.get("key", PackedByteArray()):
		var result: Dictionary = _stage_opening_threat["result"]
		_threat_version = _opening_threat_ver
		_threat_cache = result["dmg"]
		_danger = result["n"]
		_danger_attackers = result["attackers"]
		LoadClock.note("opening_threat_reused", true)


# #271: how many enemies can bring guns on each hex next turn, as hatching bands on the board (1, 2, 3 or more), in your
# turn only. The badges use attacker IDs to count distinct enemies across a ship's footprint.
var _danger := {}
var _danger_attackers := {}


func _danger_shown() -> bool:
	return danger_on and not bot and not showcase and not ended and api != null and api.phase == "player" and not V.is_empty()


func _danger_bands() -> Dictionary:
	if not _danger_shown() or not _threat_current():
		return {}
	# R148: the board hatching shows only in the Move step, as in the mockup (a ship up that can still move, nothing
	# targeted, not braced). The counts stay live for the danger badges on the fleet list and the shell either way.
	if not _move_step():
		return {}
	var out := {}
	for k in _danger:
		var n := int(_danger[k])
		if n > 0:
			out[k] = mini(n, 3)
	return out


# the Move step: a usable ship is up (or selected) with movement left, not braced, with no enemy targeted
func _move_step() -> bool:
	var id := _active_id()
	if id == "":
		id = sel
	if id == "" or not VU.has(id) or not _usable(VU[id]) or target != "":
		return false
	var u: Dictionary = VU[id]
	return not bool(u.get("braced", false)) and int(u.get("moveLeft", u.get("mp", 0))) > 0


# enemies that can bring guns on any hex of a ship next turn (0 when the counts are not in yet)
func _danger_at(u: Dictionary) -> int:
	if not _danger_shown() or not _threat_current() or board == null:
		return 0
	return _foot_danger(u.get("foot", [u]))


func _pose_foot(u: Dictionary, st: Dictionary) -> Array:
	return _R().footAt(st.q, st.r, st.f) if u.get("two_hex", false) else [st]


func _foot_danger(foot: Array) -> int:
	if foot.size() == 1:
		return int(_danger.get(board.key(foot[0].q, foot[0].r), 0))
	var attackers := {}
	for h in foot:
		for id in _danger_attackers.get(board.key(h.q, h.r), []):
			attackers[id] = true
	return attackers.size()


# ---------------------------------------------------------------- Issue 3999 (Wave 2A): the planned spot's exposure
# What the spot you plan (or the move hex you hover) is exposed to next turn, read from the same worker-computed map as the
# danger bands (threat_both: per hex, the enemies whose ready guns reach it from any hex they can end on), never a rules
# call on the main thread for the counts:
#   now, was    distinct enemies over the whole footprint (a two-hex ship counts each enemy once), at the spot and where
#               the ship stands now (_foot_danger and _danger_at count the same)
#   ids         those enemies, for the thin threat arcs
#   lethal      the worst case could end the ship: every gun that reaches lands, the armour cuts it, no shield catches it.
#               A ceiling (said as "could", never a forecast); it is the smaller of the map's damage over the footprint and
#               the sum of each enemy's ready guns
#   lethal_ids  the enemies whose own ceiling could end it alone (only their arcs take the warning)
# Empty when the counts are off or the map is not in for this rules version: the tag never shows a made-up 0.
var _ghost_threat := {}
var _rest_threat := {}


static func ghost_exposure(ghost_keys: Array, own_keys: Array, attackers: Dictionary, dmg: Dictionary) -> Dictionary:
	var ids := {}
	var raw := 0.0
	for gk in ghost_keys:
		for id in attackers.get(gk, []):
			ids[str(id)] = true
		raw += float(dmg.get(gk, 0.0))
	var was := {}
	for ok in own_keys:
		for id in attackers.get(ok, []):
			was[str(id)] = true
	return {"now": ids.size(), "was": was.size(), "ids": ids.keys(), "raw": raw}


# Issue 4407: in plain words, how many enemies could fire on the ship there next turn.
static func exposure_text(now: int, was: int) -> String:
	if now == 0:
		return "Safe"
	if was != now:
		return "%d → %d enemies can fire" % [was, now]
	return "1 enemy can fire" if now == 1 else "%d enemies can fire" % now


# One enemy's worst volley next turn: every gun the threat map counts (not flak, offline and reload at most 1), every shot,
# times its damage and the ship's damage multiplier, as threat_both sums it. Read-only.
func _raw_gun_ceiling(id: String) -> float:
	var e = api.unit(id)
	if e == null:
		return 0.0
	var mul := float(e["dmg"]) if _R().jt(e.get("dmg")) else 1.0
	var s := 0.0
	for w in e["weapons"]:
		if str(w.get("k", "")) != "flak" and _R().le(w.get("off"), 1) and _R().le(w.get("cdLeft"), 1):
			s += float(w["shots"]) * float(w["dmg"]) * mul
	return s


func _rest_exposure_ok(u: Dictionary, ability_mode: bool) -> bool:
	return _usable(u) and not ability_mode and mode == "" and wing_sel == "" and armed < 0 and inspect == "" and target == "" and aims.is_empty() and _pinned_uid == "" and not _hud_is_target_pinned() and not busy and not thinking and not ended and not bot and not showcase and not _cinematic_mode and api != null and api.phase == "player"
func _rest_threat_for(u: Dictionary) -> Dictionary:
	return {} if u.is_empty() or board == null or api == null else _ghost_threat_for(u, {"q": int(u["q"]), "r": int(u["r"]), "f": int(u.get("facing", 0)), "move_hexes": 0}, true)
func _ghost_threat_for(u: Dictionary, st, at_rest := false) -> Dictionary:
	if u.is_empty() or board == null or (not at_rest and st == null): return {}
	var foot: Array = u.get("foot", [u]) if at_rest else _pose_foot(u, st)
	var gkeys: Array = []
	var world := Vector3.ZERO
	var cells: Array = []   # each footprint hex's centre, for the spot's screen keep-out (_wave_marks)
	for h in foot:
		gkeys.append(board.key(int(h.q), int(h.r)))
		cells.append(board.hex_world(int(h.q), int(h.r), 0.6))
		world += cells[-1]
	var okeys: Array = []
	for h in u.get("foot", [u]):
		okeys.append(board.key(int(h.q), int(h.r)))
	var moved: int = _R().moveHexCount(st)
	if not at_rest and moved == 0 and int(st.get("rot", 0)) == 0 and gkeys == okeys: return {}
	var pending: bool = not _threat_current()
	var ex: Dictionary = ghost_exposure([], [], {}, {}) if pending else ghost_exposure(gkeys, okeys, _danger_attackers, _threat_cache)
	var ru = api.unit(str(u["id"]))
	var cut := 1.0 - clampf(float(_R().effectiveDefenses(ru).armor) if ru != null else 0.0, 0.0, 1.0)
	var hp := float(u.get("hp", 0))
	var caps := {}
	var sum := 0.0
	for id in ex.ids:
		caps[id] = _raw_gun_ceiling(id)
		sum += float(caps[id])
	var total := minf(sum, float(ex.raw))
	var lethal_ids: Array = []
	for id in ex.ids:
		if hp > 0.0 and minf(float(caps[id]), total) * cut >= hp:
			lethal_ids.append(id)
	ex["lethal"] = not pending and hp > 0.0 and total * cut >= hp
	ex["lethal_ids"] = lethal_ids
	ex["move"] = not at_rest; ex["pending"] = pending
	ex["world"] = world / float(maxi(1, foot.size()))
	ex["cells"] = cells
	ex["keys"] = gkeys
	var shot := _locked_blast()
	ex["shot"] = shot.duplicate(true)
	ex["blast"] = {}
	if not shot.is_empty() and ru != null:
		var source: Dictionary = _blast_shooter if _blast_shooter.get("id") == shot.shooter else VU[shot.shooter]
		ex.blast = ThreatWatch.blast_exposure(_R(), ru, st, shot, source, total, cut)
	var chips: PackedStringArray = movement_chips(_R(), ru, st, ex)
	if moved <= 0 and ru != null:
		var well: Variant = _R().B.get("well")
		if well != null and not _R().jt(ru.get("isSq")) and _R().hdist(_R().posView(ru, st.q, st.r, st.f), well) <= _R().WELL_RIM: chips.append("DEAD STAR -%d" % _R().WELL_DMG)
		if not ex.blast.is_empty(): chips.append(str(ex.blast.zone))
	ex["chips"] = chips; ex["text"] = " · ".join(chips)
	ex["ver"] = int(api.version)
	ex["unit"] = str(u["id"])
	return ex


static func movement_chips(rules, ru, st, exposure: Dictionary, shot := {}) -> PackedStringArray:
	var chips := PackedStringArray()
	if ru == null or rules.moveHexCount(st) <= 0: return chips
	var projected: Dictionary = rules.stateView(ru, st)
	var blast: Dictionary = exposure.get("blast", {})
	var zone := str(blast.get("zone", "")) if shot.is_empty() else ThreatWatch.blast_zone(rules, projected, shot)
	var well = rules.B.get("well")
	if well != null and not rules.jt(ru.get("isSq")) and rules.hdist(projected, well) <= rules.WELL_RIM:
		chips.append("DEAD STAR -%d" % rules.WELL_DMG)
	if zone != "": chips.append(zone)
	var limit := 3 if bool(exposure.get("lethal", false)) or bool(blast.get("lethal", false)) else 2
	if chips.size() >= limit: return chips
	for w in projected.weapons:
		var rake := roundi(100.0 * rules.rakeBonus(projected, w))
		if rake > 0 and rules.weaponReady(w) and not rules.unitDisarmed(projected):
			chips.append("FLANK +%d%%" % rake)
			break
	var cover: int = rules._cover_penalty(projected)
	if cover > 0 and chips.size() < limit: chips.append("COVER -%d%%" % cover)
	var evade := roundi(rules.motionHit(projected))
	if evade < 0 and chips.size() < limit: chips.append("EVASIVE %d%%" % evade)
	return chips


var _threat_busy := false
var _threat_next := {}
var _threat_out: Array = []
var _threat_inputs: Array[Callable] = []
var _replaying_inputs := false   # the waiting line is playing: what it calls acts at once
var _pressed: Array[Dictionary] = []   # what each waiting order, click, Q and E was pressed on (_press_stands)
const REVERSIBLE_BUFFER_WINDOW_MS := 400
var _rev_buffer: Dictionary = {}   # Issue #5371: single-slot reversible tactics intent buffered during player playback


func _rev_buffer_now_ms() -> int:
	return Time.get_ticks_msec()


func _clear_rev_buffer() -> void:
	_rev_buffer.clear()


func _rev_buffer_blocked_by_ui() -> bool:
	return _orders_paused() or _battle_modal_open() or ModalFocus.any_open() or _cinematic_mode \
		or _deployment_api != null or _rules_halt_shown \
		or (is_instance_valid(hud) and hud.get("load_cover") != null) \
		or _pinned_uid != "" or _hud_is_target_pinned()


# Issue #5371: open only during active human player playback/transition (never enemy turn, auto-end,
# modals, cinematic mode, kill hold, opening, targeting mode, or when threat inputs already wait ahead).
func _can_buffer_reversible() -> bool:
	return busy and not ending and not thinking and not warming and not ended and not retiring and not quitting \
		and not opening and not _final_visual_hold and not _kill_cut_holding() \
		and not bot and not showcase and api != null and api.phase == "player" \
		and _threat_inputs.is_empty() and not _rev_buffer_blocked_by_ui() \
		and mode == "" and wing_sel == ""


func _set_rev_buffer(rev_kind: String, payload := {}) -> void:
	var buf := {
		"rev_kind": rev_kind,
		"ts_ms": _rev_buffer_now_ms(),
		"gen": _gen,
		"round": int(V.get("round", 0)),
		"ship": _threat_order_ship(),
		"handover": _handover_gen,
		"turn_cut": _turn_cut,
		"mode": mode,
		"wing": wing_sel,
	}
	buf.merge(payload, true)
	_rev_buffer = buf


func _buffer_reversible_rotate(d: int) -> bool:
	if not _can_buffer_reversible():
		return false
	var over_panel: bool = _ptr_pos.x >= 0.0 and _ptr_pos.y >= 0.0 and is_instance_valid(hud) and hud.has_method("over_ui") and hud.over_ui(_ptr_pos)
	_set_rev_buffer("rotate", {"dir": -1 if d < 0 else 1, "under": Vector2i(99999, 99999) if over_panel else hover})
	return true


func _buffer_reversible_click() -> bool:
	if not _can_buffer_reversible():
		return false
	if hover.x == 99999:
		_clear_rev_buffer()
		return true
	var u := _unit_at(hover.x, hover.y)
	if not u.is_empty():
		if u["side"] == "player" and not u.get("squadron", false) and not u.get("dead", false) and str(u["id"]) != sel:
			_set_rev_buffer("select_ship", {"ship_id": str(u["id"]), "hex": hover})
		else:
			# Enemy click (Fire/Target), own-ship click (Confirm/Cancel), or wing click: never buffered.
			_clear_rev_buffer()
		return true
	_set_rev_buffer("move_preview", {"hex": hover})
	return true


func _buffer_reversible_next_ship(how := "tab") -> bool:
	if not _can_buffer_reversible() or _active_id() == "":
		return false
	_set_rev_buffer("next_ship", {"how": how})
	return true


func _rev_buffer_stands(buf: Dictionary) -> bool:
	if buf.is_empty() or _stale(int(buf.get("gen", -1))):
		return false
	var age_ms: int = _rev_buffer_now_ms() - int(buf.get("ts_ms", -1))
	if age_ms < 0 or age_ms > REVERSIBLE_BUFFER_WINDOW_MS:
		return false
	if int(buf.get("round", -1)) != int(V.get("round", 0)):
		return false
	if int(buf.get("handover", -1)) != _handover_gen:
		return false
	if int(buf.get("turn_cut", -1)) != _turn_cut:
		return false
	if str(buf.get("ship", "")) != _threat_order_ship():
		return false
	if mode != "" or wing_sel != "" or str(buf.get("mode", "")) != "" or str(buf.get("wing", "")) != "":
		return false
	if target != "" or not aims.is_empty() or atk != null:
		return false
	return true


func _replay_rev_buffer(g: int) -> void:
	if _rev_buffer.is_empty():
		return
	if _stale(g) or quitting or retiring or ended or ending or thinking or warming \
			or opening or _final_visual_hold or _kill_cut_holding() \
			or api == null or api.phase != "player" or _rev_buffer_blocked_by_ui():
		_clear_rev_buffer()
		return
	if busy or _threat_busy or not _threat_inputs.is_empty():
		if not _rev_buffer_stands(_rev_buffer):
			_clear_rev_buffer()
		return
	# Control has reopened: take and clear the slot immediately so it can never replay twice.
	var buf: Dictionary = _rev_buffer.duplicate()
	_rev_buffer.clear()
	if not _can_act() or not _press_stands(buf) or not _api_join():
		return
	if sel != "" and (_reach_sel != sel or _reach_ver != int(api.version)):
		_update_reach()
	match str(buf.get("rev_kind", "")):
		"rotate":
			var d: int = int(buf.get("dir", 0))
			if d != -1 and d != 1:
				return
			var u := _sel_unit()
			if u.is_empty() or not _usable(u):
				return
			var under: Vector2i = buf.get("under", Vector2i(99999, 99999))
			var turn := _turn_on(under)
			turn["cut"] = _turn_cut
			if turn["kind"] == "self":
				if atk != null:
					return
				var rot: int = (int(plan["rot"]) if plan != null and plan.has("rot") else 0) + d
				if rot > 3: rot -= 6
				if rot < -3: rot += 6
				if rot != 0 and not _turns_ok(rot):
					return
			elif turn["kind"] == "plan":
				if not reach_alt.has(plan_k) or (reach_alt[plan_k] as Array).is_empty():
					return
			elif turn["kind"] == "hover":
				var hk := str(turn["at"])
				if not reach_alt.has(hk) or (reach_alt[hk] as Array).is_empty():
					return
			else:
				return
			_rotate(d, turn)
		"move_preview":
			var at: Vector2i = buf.get("hex", Vector2i(99999, 99999))
			if at.x == 99999 or board == null:
				return
			var u := _sel_unit()
			if u.is_empty() or not _usable(u):
				return
			var hk: String = board.key(at.x, at.y)
			if hk == _own_hex() or not reach_map.has(hk) or not _unit_at(at.x, at.y).is_empty():
				return
			# Hard safety: never commit an already-planned hex from the reversible buffer.
			if plan != null and plan_k == hk:
				return
			_plan_step()
			plan = _hover_state(hk)
			plan_k = hk
			_plan_press_gen += 1
			if atk != null:
				if _pinned_uid == target:
					_pinned_uid = ""
					_hud_unpin_target()
					_sync_pinned_inspect()
				target = ""
			atk = null
			_aims_check()
			plog.note("plans")
			if sfx != null:
				sfx.play("ui_click")
			_refresh_ui()
		"select_ship":
			var sid := str(buf.get("ship_id", ""))
			var at: Vector2i = buf.get("hex", Vector2i(99999, 99999))
			if sid == "" or sid == sel or _active_id() != "":
				return
			var target_u: Dictionary = VU.get(sid, {})
			if target_u.is_empty() or not _usable(target_u):
				return
			if at.x != 99999 and str(_unit_at(at.x, at.y).get("id", "")) != sid:
				return
			select(sid, "pick")
			up_idx = _fleet_index(sid)
			_mark_handover()
		"next_ship":
			if _active_id() != "":
				return
			if _ready_ships().size() <= 1:
				return
			_next_ship(str(buf.get("how", "tab")))


# Orders given earlier have not played yet. A new one goes behind them, as if the worker were still running: the line plays a
# moment after the worker is collected, and a click or a key in between must not overtake it (Astra on PR 4412). Esc, the
# right button and picking a ship never wait: they drop the line and act on what is on the screen now.
func _inputs_waiting() -> bool:
	return not _threat_inputs.is_empty() and not _replaying_inputs


# Every way to take orders back comes here: Esc, the right button, Cancel, a closed target card or pin, another ship, and a
# battle that begins or ends. What has not played yet goes, with all that was kept about it, so nothing given before can act
# after (Chair Gate on PR 4412). Cinematic view does not come here: it holds the line as it is.
# "reset" leaves nothing. The others leave a ship's automatic end, which is not the player's order. "cancel" also leaves a
# Q or E that turns the preview under the pointer ahead of any order: with no wait Esc does not turn it back either.
func _clear_queued_inputs(why := "reset") -> void:
	_clear_rev_buffer()
	if _replaying_inputs and why in ["cancel", "switch"]:
		return   # a click in the line that cancels, or picks a ship: what was given after it still counts
	var kept: Array[Callable] = []
	var kept_pressed: Array[Dictionary] = []
	var previews := why == "cancel"
	for input in _threat_inputs:
		if _is_auto_end(input):
			if why != "reset":
				kept.append(input)
			continue
		var order: Dictionary = input.get_bound_arguments().back()
		var turn: Dictionary = order.get("turn", {})
		previews = previews and _press_stands(order) and str(turn.get("kind", "")) == "hover" and _press_stands(turn)
		if previews:
			turn["cut"] = _turn_cut + 1
			kept.append(input)
			kept_pressed.append_array([order, turn])
	_threat_inputs = kept
	_pressed = kept_pressed
	_click_q = {}
	_turn_cut += 1


# The orders Esc never takes back once they are given. All others put something up that it can: a plan, an aim, an armed ram.
const SENT_ORDERS: Array[String] = ["_end_ship", "_confirm", "_undo", "vs_end_ship", "vs_confirm", "vs_undo", "vs_brace", "brace", "role", "stance"]


# Something waits that Esc would take back had it played. A press that is void already does not count, so it never keeps Esc
# from the menu (Neon on PR 4412).
func _cancellable_waits() -> bool:
	if not _inputs_waiting():
		return false
	for input in _threat_inputs:
		if _is_auto_end(input):
			continue
		var order: Dictionary = input.get_bound_arguments().back()
		var turn: Dictionary = order.get("turn", {})
		if _press_stands(order) and (turn.is_empty() or _press_stands(turn)) and _puts_something_up(order, turn):
			return true
	return false


# Would this order put up a plan, an aim, a card or an armed ram? Asked with the screen clear and in the order they were
# given, so one that changes nothing leaves it clear for the next. The rules are the worker's now: only what is known already
# is read, and what is not known counts as a yes.
func _puts_something_up(order: Dictionary, turn: Dictionary) -> bool:
	if order.has("hex"):
		var at: Vector2i = order["hex"]
		var u := _unit_at(at.x, at.y)
		if not u.is_empty():
			return str(u["id"]) != sel
		return at.x != 99999 and (reach_map.has(board.key(at.x, at.y)) or (reach_map.is_empty() and _threat_busy))
	if not turn.is_empty():
		return str(turn["kind"]) != "hover"
	var known = _ui_cache.get("%s|%d" % [sel, api.version])
	match str(order["does"]):
		"vs_ram", "ram": return known == null or known.get("ram") is Dictionary
		"vs_ability", "ability": return known == null or _ability_lit(known)
		"toggle_weapon", "called": return false   # both change an aim, and there is none
	return str(order["does"]) not in SENT_ORDERS


# Keep player intents in arrival order without blocking on the rules worker. Use the cached view to remember
# the ship and round, so a queued order can survive playback but cannot carry over to another activation.
func _queue_threat_input(action: Callable, ship_order := true, turn := {}) -> bool:
	if ending and ship_order:
		return true  # the toast has already handed the ship off, even if a worker is still finishing
	if not (_threat_busy or _inputs_waiting()) or busy or thinking or warming or ended or retiring or quitting or api == null or api.phase != "player":
		return false
	if not ship_order:
		if not _is_auto_end(action):
			_clear_rev_buffer()
		_threat_inputs.append(action)
		return true
	_clear_rev_buffer()
	var does := str(action.get_method())
	if does in ["_on_action", "_on_battle_action"]:
		does = str(action.get_bound_arguments()[0])
	var order := {"ship": _threat_order_ship(), "round": int(V.get("round", 0)), "turn": turn, "does": does}
	if does == "vs_end_ship" or (does == "_end_ship" and action.get_bound_arguments()[0] != "nothing_left"):
		order["handover"] = _handover_gen
	_pressed.append(order)
	if not turn.is_empty():
		_pressed.append(turn)
	_threat_inputs.append(_replay_threat_order.bind(action, order))
	return true


func _threat_order_ship() -> String:
	var active := _active_id()
	return sel if active == "" else active


func _replay_threat_order(action: Callable, order: Dictionary) -> void:
	if ending or order.is_empty() or (order["ship"] != "" and not _usable(VU.get(order["ship"], {}))):
		return
	action.call()


func _hud_key_bindings_open() -> bool:
	return is_instance_valid(hud) and is_instance_valid(hud.get("key_bindings_drawer"))


func _battle_modal_open() -> bool:
	return is_instance_valid(hud) and (is_instance_valid(hud.get("menu")) or is_instance_valid(hud.get("ask_panel")) or is_instance_valid(hud.get("endcard")) or _hud_key_bindings_open())


func _replay_threat_inputs(g: int) -> void:
	# A replayed order can start playback or open a prompt. Check again before removing the next intent.
	while not _threat_inputs.is_empty() and not _stale(g) and not quitting and _ready_for_input() and not _battle_modal_open():
		if _orders_paused():
			return   # F9 leaves deferred calls running. _process retries once the tree resumes.
		if _cinematic_mode and not _threat_inputs.any(_is_auto_end):
			# Issue 4407: every order and click waits for the deck to come back (_set_cinematic), however it was given. A
			# ship with nothing left to do still ends by itself, as it does when the worker is idle.
			return
		_void_stale_presses()
		if _threat_inputs.is_empty():
			break
		var action: Callable = _threat_inputs.pop_at(_threat_inputs.find_custom(_is_auto_end) if _cinematic_mode else 0)
		_replaying_inputs = true
		action.call()
		_replaying_inputs = false
		if quitting or api == null or _stale(g):
			return
		if busy:
			continue   # a command plays out now: a press made on the board before it is judged by that board
		_read_pressed_again()
	if _threat_inputs.is_empty():
		_pressed.clear()
		if not _rev_buffer.is_empty():
			_replay_rev_buffer(g)


# For good: an older order that brings the same state back does not bring the press back. A void click takes all that was given
# after it along: E and Enter were for the hex it would have planned, not for whatever stands there now.
func _void_stale_presses() -> void:
	var lost := _threat_inputs.find_custom(func(input: Callable) -> bool:
		return input.get_method() == &"_click_replay" and not _press_stands(input.get_bound_arguments().back()))
	for i in range(_threat_inputs.size() - 1, lost - 1 if lost >= 0 else _threat_inputs.size() - 1, -1):
		if not _is_auto_end(_threat_inputs[i]):
			_threat_inputs.pop_at(i).get_bound_arguments().back().clear()
	for p in _pressed:
		if not _press_stands(p):
			p.clear()
	_pressed = _pressed.filter(func(p: Dictionary) -> bool: return not p.is_empty())


# Only for presses that stood a moment ago (_void_stale_presses). An empty one has just played.
func _read_pressed_again() -> void:
	for p in _pressed:
		# A move or turn follows an earlier pick. End belongs only to the ship up at the press.
		if not p.is_empty() and not p.has("handover"):
			p.merge(_turn_on(p["under"]) if p.has("under") else {"ship": _threat_order_ship()} if p.has("ship") else _click_on(), true)


# A waiting order keeps the ship and the round it was given to. A click, Q or E also keeps the plan, the aims, the pin and an
# armed ram or ability. What an older order changes as the line plays is read again for those behind it, as if it had been so
# at the press. When anything else changed it (a new pin, the next round), what was pressed on it is void (Astra on PR 4412).
func _press_stands(p: Dictionary) -> bool:
	if p.has("rev_kind"):
		return _rev_buffer_stands(p)
	if p.has("ship"):
		return p.get("handover", _handover_gen) == _handover_gen and p["ship"] == _threat_order_ship() and p["round"] == int(V.get("round", 0))
	return _turn_stands(p) if p.has("under") else _click_fits(p)


static func _is_auto_end(action: Callable) -> bool:
	return action.get_method() == &"_auto_end_finish"


# polls completion each frame; whoever sees it finished first reaps it once (_threat_reap)
func _threat_wait(tid: int) -> void:
	while _threat_tid == tid and not WorkerThreadPool.is_task_completed(tid):
		if not is_inside_tree():
			return   # _exit_tree drains it
		await get_tree().process_frame
	if _threat_tid != tid:
		return  # already reaped
	_threat_reap()


func _threat_done() -> void:
	if _clock_opening: LoadClock.mark("opening_threat_publish")
	var under_cover := _threat_under_cover
	_threat_under_cover = false
	if under_cover: LoadClock.note("opening_threat_prefetched", true)
	_threat_busy = false
	if _fill_reach():
		_void_stale_presses()
		_read_pressed_again()   # a Q or E over what is a blue hex now was pressed on that hex
	if not _threat_inputs.is_empty():
		_replay_threat_inputs.call_deferred(_gen)
	var idle := _threat_idle()
	if api == null or (not idle and not under_cover) or _threat_pending_version != int(api.version):
		_threat_request.call_deferred()
		return
	if _threat_next.has("dmg"):
		_threat_version = _threat_pending_version
		_threat_cache = _threat_next["dmg"]
		_danger = _threat_next["n"]
		_danger_attackers = _threat_next["attackers"]
		if not _opening_threat_key.is_empty() and _threat_version == _opening_threat_ver:
			_stage_opening_threat = {"key": _opening_threat_key,
				"result": {"dmg": _threat_cache, "n": _danger, "attackers": _danger_attackers}}
	if _threat_next.has("one"):
		_threat_one = _threat_next["one"]
		_threat_one_for = _threat_one_pending
		_threat_one_ver = _threat_pending_version
	if not idle:
		return   # The opening runner draws the first playable HUD after the banner.
	# the danger badges on the fleet list and the shell, and any UI pass that waited for this publish
	_refresh_ui.call_deferred()
	_overlay.call_deferred()
	_ptr_refresh.call_deferred()   # the stationary pointer: tip, panel and target as of this result


# issue 1433: after a publish, the pointer reads that answered "pending" are redone where the pointer stands
func _ptr_refresh() -> void:
	if quitting or retiring or not is_inside_tree() or api == null or board == null or not is_instance_valid(hud):
		return
	var was := _ptr_stale
	_ptr_stale = false
	if not was or hover.x == 99999 or get_viewport().gui_get_hovered_control() != null:
		return
	_ptr_depth += 1
	var hu := _unit_at(hover.x, hover.y)
	var hid := str(hu["id"]) if not hu.is_empty() else ""
	var over_card: bool = hud.get("target_card") != null and hud.target_card.is_pinned_point(_ptr_pos)
	if api.phase == "player" and not busy and sel != "":
		if target == "":
			hud.set_panel(_panel_info())
			hud.set_target(_target_info())
	_sync_ship_hover(hid, _ptr_pos, over_card)
	_ptr_depth -= 1


# what a click acts on, as it stands now
func _click_on() -> Dictionary:
	return {"v": int(api.version), "sel": sel, "plan_k": plan_k, "target": target, "pinned": _pinned_uid, "inspect": inspect, "aim_count": aims.size(), "mode": mode, "wing": wing_sel}


func _click_fits(q: Dictionary) -> bool:
	if q.is_empty() or _stale(int(q["gen"])):
		return false
	var now := _click_on()
	return now.keys().all(func(k: String) -> bool: return q[k] == now[k])


# issue 1433: a click made while the threat worker ran, played once now if nothing it depended on has changed
func _click_replay(q: Dictionary) -> void:
	var fits := not quitting and api != null and _click_fits(q) and _can_act()
	var at: Vector2i = q.get("hex", hover)
	var from_pre_plan := bool(q.get("from_pre_plan", false))
	q.clear()
	if not fits:
		return
	if at != hover:
		hover = at
		board.set_hover(at.x, at.y)
	var prev_pre_plan := _click_from_pre_plan_press
	_click_from_pre_plan_press = from_pre_plan
	_on_click()
	_click_from_pre_plan_press = prev_pre_plan
	# the pointer may have moved on since the click: put the hover back where it stands now
	if is_inside_tree() and not retiring and (_ray_hex(_ptr_pos) != hover or hud.over_ui(_ptr_pos)):
		_on_hover(_ptr_pos)


# target hexes for nova and blink
func _ability_hexes() -> Array:
	if sel == "" or not (mode in ["nova", "blink"]):
		return []
	var out: Array = []
	for h in _ui(sel).get("ability", {}).get("hexes", []):
		out.append({"q": int(h["q"]), "r": int(h["r"])})
	return out


# ---------------------------------------------------------------- issue 1444: forecasts before Ram, Board and Nova

const _HEX_DIRS := [Vector2i(1, 0), Vector2i(1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(0, 1)]


static func _hex_d(aq: int, ar: int, bq: int, br: int) -> int:
	return int((absi(aq - bq) + absi(aq + ar - bq - br) + absi(ar - br)) / 2)


# Ram is two presses: the first (X or the Ram button) arms it and shows the run, the target, the damage and the recoil;
# the second (X or the button again, Enter, or a click on the rammed ship) commits. Esc or Cancel drops it.
static var _bb_re: RegEx = null   # not GPU: a compiled text pattern, built once (issue 1437 item 9)


static func _strip_bb(t: String) -> String:
	if _bb_re == null:
		_bb_re = RegEx.create_from_string("\\[/?[a-z]+(=[^\\]]*)?\\]")
	return _bb_re.sub(t, "", true)


func _ram_press() -> void:
	if not _ship_can_order():
		return
	if mode == "ram":
		_ram_commit()
		return
	var rm = _ui(sel).get("ram")
	if not rm is Dictionary:
		hud.toast(_ram_refusal(_sel_unit()))
		return
	_enter_targeting_mode("ram")
	plog.note("arms ram")
	_press_click()
	_refresh_ui()


# Issue 4554: H, C and X used to do nothing at all when the order was not open. Each says why in one line, as B does. While
# a turn plays out or the enemy acts they stay quiet, as every order key does.
func _ship_can_order() -> bool:
	if not _can_act():
		return false
	if sel == "" or not _usable(_sel_unit()):
		hud.toast("Pick one of your ready ships first.")
		return false
	return true


static func _ram_refusal(u: Dictionary) -> String:
	if u.get("braced", false):
		return "A braced ship can't ram."
	if int(_z0(u.get("moveLeft"))) <= 0:
		return "Can't ram after firing." if u.get("fired", false) else "No movement left to ram with."
	return "Ram needs an enemy dead ahead and room to charge."


func _ability_refusal(u: Dictionary) -> String:
	var ab := str(u.get("ab")) if u.get("ab") != null else ""
	if ab in ["", "launch"]:
		return "This ship has no ability to use."
	var named := str(TBL.get("ABILITIES", {}).get(ab, {}).get("n", "The ability"))
	var cd := int(_z0(u.get("abCd")))
	if cd > 0:
		return "%s is ready in %d round%s." % [named, cd, "" if cd == 1 else "s"]
	return "%s would do nothing right now." % named


func _command_refusal() -> String:
	var info: Dictionary = api.command_info() if api.has_method("command_info") else {}
	if info.get("reserve_pending", false):
		return "Your second Command is ready next round."
	return "Your Command is already used this battle." if info.get("used", false) else "You have no Command to give."


func _ram_commit() -> void:
	_exit_targeting_mode()
	if sel == "" or not _can_act() or not _api_join() or not (_ui(sel).get("ram") is Dictionary):
		_refresh_ui()
		return
	var id := sel
	plog.act("ram")
	sfx.play("ui_confirm")
	_cmd(func(): return api.ram(id))


# the ram forecast in plain words (BBCode); short drops the second line of how to commit
func _ram_forecast(id: String, short := false) -> String:
	var rm = _ui(id).get("ram")
	if not rm is Dictionary:
		return ""
	var su: Dictionary = VU.get(id, {})
	var tu: Dictionary = VU.get(rm["target"], {})
	var sec := str(SEC_LBL.get(str(rm["section"]), str(rm["section"]))).to_lower()
	var run := (rm["path"] as Array).size()
	var t := "[b][color=#ffb23e]Ram %s[/color][/b]: a %d-hex run into it. About [color=#ffad3b]%d hull[/color] to its %s" % [_name(rm["target"]), run, int(rm["dmg"]), sec]
	if int(rm["soak"]) > 0:
		t += " (its shield soaks %d)" % int(rm["soak"])
	t += "; [color=#ff8a72]%d recoil[/color] to your prow. 35%% system hit." % int(rm["recoil"])
	if not tu.is_empty() and float(rm["dmg"]) >= float(tu["hp"]):
		t += " [color=#ffad3b]That should destroy it.[/color]"
	if not su.is_empty() and float(rm["recoil"]) >= float(su["hp"]):
		t += "\n[color=#ff4a4a][b]Warning: the recoil will destroy your own ship (hull %s).[/b][/color]" % Words.hull_text(su["hp"])
	t += " The ship stops there for the round."
	if not short:
		t += "\n[b]Click the target or press %s to ram.[/b] A ram can't be taken back." % KeyBindings.confirm_keys()
	return t




# the nova shell's blast around a centre hex: the 7 hexes, every ship inside, and the friendly ones (empty unless the
# hex is one the shell can be aimed at)
func _nova_blast(q: int, r: int) -> Dictionary:
	var out := {"hexes": [], "hit": [], "friends": []}
	if mode != "nova" or q == 99999:
		return out
	var ok := false
	for h in _ability_hexes():
		if int(h["q"]) == q and int(h["r"]) == r:
			ok = true
			break
	if not ok:
		return out
	out["hexes"] = _blast_hexes(q, r)
	for x in V.get("units", []):
		if x["dead"] or hex_distance(x, {"q": q, "r": r}) > 1:
			continue
		out["hit"].append(x)
		if x["side"] == "player":
			out["friends"].append(x)
	return out


func _blast_hexes(q: int, r: int) -> Array:
	var c := Vector2i(q, r)
	var hexes := [c]
	for d: Vector2i in _HEX_DIRS:
		var h := c + d
		if board.index.is_empty() or board.on_board(h.x, h.y): hexes.append(h)
	return hexes


func _nova_tip(q: int, r: int) -> String:
	# issue 1433: nova_preview takes the rules lock; never call it while the threat worker owns the rules (a pointer
	# handler gets "pending" here and the publish redraws the tip)
	if not _api_join():
		return ""
	var blast := _nova_blast(q, r)
	if (blast["hexes"] as Array).is_empty():
		return "[b]Spinal shell[/b]\n[color=#a7b09d]Out of the shell's reach: pick a white hex 3 to 9 ahead.[/color]"
	# the raw damage per ship comes from the rules (rules.gd novaDamage, the same call the hit makes)
	var t := "[b][color=#ffd27a]Spinal shell[/color][/b]\nBlasts this hex and the 6 around it, 30% through shields. Damage before shields and armor:"
	var foes: Array = []
	var mine: Array = []
	for p in api.nova_preview(sel, q, r):
		var x: Dictionary = VU.get(p["id"], {})
		if x.is_empty():
			continue
		(mine if x["side"] == "player" else foes).append("%s (%s, %d)" % [str(x["name"]), "centre" if bool(p["centre"]) else "ring", int(round(float(p["dmg"])))])
	if not foes.is_empty():
		t += "\nHits: %s." % ", ".join(PackedStringArray(foes))
	if not mine.is_empty():
		t += "\n[color=#ff4a4a][b]Friendly fire: %s.[/b][/color]" % ", ".join(PackedStringArray(mine))
	if foes.is_empty() and mine.is_empty():
		t += "\n[color=#a7b09d]No ship inside the blast.[/color]"
	t += "\n[color=#ff8a3a]Click to fire. Esc cancels.[/color]"
	return t


# the dead star's pull on a hex, as one line for the move tip ("" away from it or on a board without it)
func _well_line(q: int, r: int) -> String:
	var W = api.world_info().get("well") if api != null else null
	if not W is Dictionary:
		return ""
	var R = _R()
	var d := _hex_d(q, r, int(W["q"]), int(W["r"]))
	var star: String = R.dead_star_name(R.RUN)
	if d <= int(R.WELL_RIM):
		return "[color=#ff8a72]%s rim: %d hull damage to a ship here at each round start (it still gets +1 movement).[/color]" % [star, int(R.WELL_DMG)]
	if d <= int(R.WELL_PULL):
		return "[color=#c79bff]%s pull: a ship here is dragged 1 hex inward at each round start, with +1 movement.[/color]" % star
	if d <= int(R.WELL_ASSIST):
		return "[color=#9fd4ff]%s slingshot: +1 movement at each round start, no pull.[/color]" % star
	return ""


# Council item 23 (issue 1403): the Hold objective's rule in one sentence, for the hover on the relay hex and the six hexes
# around it (the rules count a ship within 1 hex, objectiveTick), and for the map key. Fighters never count.
const RELAY_RULE := "Start a round with a ship on the relay or next to it and no enemy ship there to score 1 (Wings do not count). First to 3 wins, or break their fleet."
const RELAY_COL := "#ffc759"   # board.gd RELAY_LABEL_COL, the relay hex's gold


func _relay_hex():
	var o = V.get("obj")
	if o is Dictionary and str(o.get("type", "")) == "hold" and o.get("hex") is Dictionary:
		return Vector2i(int(o["hex"]["q"]), int(o["hex"]["r"]))
	return null


# "" off the relay and its ring, or on a board without one
func _relay_line(q: int, r: int) -> String:
	var h = _relay_hex()
	if h == null or _hex_d(q, r, h.x, h.y) > 1:
		return ""
	var o: Dictionary = V["obj"]
	return "[b][color=%s]%s[/color][/b] [color=#a7b09d](you %d/3, them %d/3)[/color]\n%s" % [RELAY_COL,
		"Relay" if Vector2i(q, r) == h else "Next to the relay", int(o.get("score", 0)), int(o.get("escore", 0)), RELAY_RULE]


func _unit_at(q: int, r: int) -> Dictionary:
	for u in V.get("units", []):
		if not u["dead"] and int(u["q"]) == q and int(u["r"]) == r and not _wing_due.has(str(u["id"])):
			return u
	for u in V.get("units", []):   # R497: a two-hex ship is picked, aimed at and shot from either of its hexes
		if not u["dead"] and bool(u.get("two_hex", false)):
			for h in u.get("foot", []):
				if int(h["q"]) == q and int(h["r"]) == r:
					return u
	return {}


# ---------------------------------------------------------------- input

var _board_press := false
var _board_release := false
var _board_press_busy := false
var _plan_press_gen := 0
var _board_press_plan_gen := -1
var _click_from_pre_plan_press := false
var _kill_pan_press: InputEventMouseButton
var _kill_panning := false
var _rmb_press := false
var _rmb_start := Vector2.ZERO
var _rmb_max_drag := 0.0
var _modal_up := false


# Issue 4283: a press whose release may never come back (focus lost, the game paused, a modal opened or closed) ends here:
# no stuck camera drag, no board click and no right-click cancel out of a half-finished gesture.
func _cancel_gesture() -> void:
	_kill_pan_press = null
	_kill_panning = false
	_board_press = false
	_board_release = false
	_board_press_busy = false
	_board_press_plan_gen = -1
	_click_from_pre_plan_press = false
	_rmb_press = false
	_rmb_max_drag = 0.0
	if is_instance_valid(cam) and cam is CamRig:
		cam.cancel_drag()


# Motion that no longer carries a pressed button: its release went somewhere else. A late one must not click the board
# under the pointer or cancel an order.
func _press_lost(motion: InputEventMouseMotion) -> bool:
	return ((_board_press or _kill_panning) and not motion.button_mask & MOUSE_BUTTON_MASK_LEFT) \
		or (_rmb_press and not motion.button_mask & MOUSE_BUTTON_MASK_RIGHT)


func _watch_modals() -> void:
	var up := _deployment_api != null or ModalFocus.any_open() or _battle_modal_open()
	if up != _modal_up:
		_modal_up = up
		if up:
			_clear_rev_buffer()
		_cancel_gesture()


func _sync_input_state() -> InputState:
	if mode != "" or wing_sel != "":
		input_state = InputState.MODE_TARGETING
	elif target != "" or not aims.is_empty() or atk != null:
		input_state = InputState.AIM_CONFIRMED
	elif plan != null:
		input_state = InputState.MOVE_PLANNED
	else:
		input_state = InputState.IDLE
	return input_state


func _in_targeting_mode() -> bool:
	return _sync_input_state() == InputState.MODE_TARGETING


func _has_open_plan() -> bool:
	return _sync_input_state() in [InputState.MOVE_PLANNED, InputState.AIM_CONFIRMED]


func _aim_holds_hover() -> bool:
	return _sync_input_state() == InputState.AIM_CONFIRMED or target != "" or not aims.is_empty() or _pinned_uid != ""


func _move_hover_locked(p := Vector2(-1.0, -1.0)) -> bool:
	if _aim_holds_hover():
		return true
	var pt := p if p.x >= 0.0 and p.y >= 0.0 else _ptr_pos
	if pt.x >= 0.0 and pt.y >= 0.0 and is_instance_valid(hud) and hud.over_ui(pt):
		return true
	return false


func _enter_targeting_mode(new_mode: String, new_wing := "") -> void:
	_plan_clear()
	armed = -1
	cmd_armed_t = -9.0
	mode = new_mode
	wing_sel = new_wing
	_sync_input_state()
	if is_instance_valid(hud) and hud.has_method("hide_tip"): hud.hide_tip()


func _exit_targeting_mode() -> void:
	mode = ""
	wing_sel = ""
	cmd_armed_t = -9.0
	_sync_input_state()
	if is_instance_valid(hud) and hud.has_method("hide_tip"): hud.hide_tip()


func _can_rmb_cancel() -> bool:
	return not _cinematic_mode and _can_cancel()


# There is something to take back, on the screen or still waiting.
func _can_cancel() -> bool:
	return _cancellable_waits() or _sync_input_state() != InputState.IDLE or _pinned_uid != "" or _hud_is_target_pinned() \
		or armed >= 0 or inspect != "" or cmd_armed_t > -8.0


func _clear_board_hover() -> void:
	if quitting or retiring:
		return
	var had_hover := hover.x != 99999 or _hover_uid != "" \
		or (is_instance_valid(arrow) and arrow.visible) \
		or (not _has_open_plan() and not _ghost_threat.is_empty())
	hover = Vector2i(99999, 99999)
	if is_instance_valid(board):
		board.set_hover(99999, 99999)
	if _hover_uid != "":
		if views.has(_hover_uid) and is_instance_valid(views[_hover_uid]):
			views[_hover_uid].set_hot(false)
		_hover_uid = ""
	_hud_clear_hover_ship()
	if is_instance_valid(hud) and hud.has_method("show_tip"):
		hud.show_tip("", Vector2.ZERO)
	if had_hover and api != null and is_instance_valid(board):
		_overlay()
	_sync_target_silhouette()


func _take_kill_press(e: InputEvent) -> bool:
	if not _kill_cut_holding() or not e.is_pressed() or e.is_echo() or _battle_modal_open():
		return false
	if e is InputEventKey:
		if CamRig.is_pan_key(e):
			_on_manual_camera()
			return true
	elif e is InputEventMouseButton and e.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		_cancel_gesture()
		if e.button_index == MOUSE_BUTTON_LEFT and cam is CamRig and cam.input_enabled and not hud.over_ui(e.position):
			_kill_pan_press = e.duplicate()
	else:
		return false
	_kill_skip()
	return true


func _input(e: InputEvent) -> void:
	if e is InputEventMouse:
		_ptr_pos = e.position   # before the HUD can take the event, so a pointer at rest on a panel is known to be there
	if _deployment_api != null:
		# Keep keys away from focused controls and board shortcuts before Godot dispatches them.
		# Issue 4590: the right button skips nothing. It turns the camera in battle, and a skipped skill cannot be taken back.
		if e is InputEventKey and e.pressed and not e.echo and e.keycode in [KEY_ESCAPE, KEY_1, KEY_KP_1]:
			get_viewport().set_input_as_handled()
			_pick_skill_target("")
		elif e is InputEventMouseMotion and is_instance_valid(_deploy_grid):
			_deploy_grid.point_at(e.position)
		elif e is InputEventMouseButton and e.pressed:
			# Leave the picker rows, Skip and fleet paging to the ledger's normal GUI handler.
			var ledger: Control = hud.ledger
			var local_position: Vector2 = ledger.get_global_transform_with_canvas().affine_inverse() * e.position
			if not ledger._has_point(local_position):
				get_viewport().set_input_as_handled()
				if e.button_index == MOUSE_BUTTON_LEFT and is_instance_valid(_deploy_grid):
					var cell = _deploy_grid.open_at(e.position)
					if cell != null and _deployment_api.pick_skill_hex(cell.x, cell.y):
						_finish_skill_pick(false)
		elif not e is InputEventMouse:
			get_viewport().set_input_as_handled()
		return
	# Take the skip before a focused HUD button can also act on it.
	if _take_kill_press(e):
		get_viewport().set_input_as_handled()
		return
	if e is InputEventMouseMotion:
		# A skip starts no drag. If that press becomes a pan, start at the pose on screen
		# and cancel the smooth return, without ever arming a board click.
		if _kill_pan_press != null:
			if not e.button_mask & MOUSE_BUTTON_MASK_LEFT or not cam.input_enabled:
				_kill_pan_press = null
			elif maxf(e.position.distance_to(_kill_pan_press.position), e.relative.length()) > CamRig.drag_slop(get_viewport()):
				cam.enter_cut(cam.applied_pose())
				cam.handle_input(_kill_pan_press)
				_kill_pan_press = null
				_kill_panning = true
				cam.handle_input(e)
				get_viewport().set_input_as_handled()
				return
		if _press_lost(e):
			_cancel_gesture()
		if _rmb_press:
			_rmb_max_drag = maxf(_rmb_max_drag, e.position.distance_to(_rmb_start))
		return
	if not e is InputEventMouseButton or cam == null:
		return
	# End camera gestures before the GUI can consume their releases. Only an unhandled press can start one.
	if e.button_index == MOUSE_BUTTON_RIGHT:
		if e.pressed:
			_rmb_press = kill_hold_until <= 0.0
			_rmb_start = e.position
			_rmb_max_drag = 0.0
		else:
			cam.handle_input(e)
			var was_rmb := _rmb_press
			var drag := maxf(_rmb_max_drag, e.position.distance_to(_rmb_start))
			_rmb_press = false
			_rmb_max_drag = 0.0
			if was_rmb and drag <= CamRig.drag_slop(get_viewport()):
				_clear_rev_buffer()
				if api != null and not ended and not _rules_halt_shown \
						and not warming and kill_hold_until <= 0.0 and is_instance_valid(hud) \
						and hud.get("endcard") == null and not is_instance_valid(hud.get("menu")) \
						and not is_instance_valid(hud.get("ask_panel")) and hud.get("load_cover") == null \
						and not _hud_key_bindings_open() and _can_rmb_cancel():
					_cancel_step("rmb")
	elif e.button_index == MOUSE_BUTTON_LEFT:
		_kill_pan_press = null
		# A pan that began on a skip also needs its release, but never had a board press.
		var dragged: bool = not e.pressed and (_board_press or _kill_panning) and cam.handle_input(e)
		_board_release = not e.pressed and _board_press and not dragged
		_click_from_pre_plan_press = _board_release and (_board_press_busy or _board_press_plan_gen != _plan_press_gen)
		_kill_panning = false
		_board_press = false
		_board_press_busy = false
		_board_press_plan_gen = -1


static func _is_escape_key(e: InputEvent) -> bool:
	return e is InputEventKey and ((e as InputEventKey).keycode == KEY_ESCAPE or ((e as InputEventKey).keycode == KEY_NONE and (e as InputEventKey).physical_keycode == KEY_ESCAPE))


func _unhandled_input(e: InputEvent) -> void:
	if _deployment_api != null or api == null or (e is InputEventMouse and hud.get("endcard") != null):
		return
	# Issue 2463 (Neon on PR 2470): under the "Preparing the battle" cover nothing behind it takes a key (Esc, the camera
	# and view keys); the cover's own sheet already stops the mouse (hud.gd loading()).
	if e is InputEventKey and (warming or hud.get("load_cover") != null):
		get_viewport().set_input_as_handled()
		return
	if _hud_key_bindings_open():
		return
	if opening and not _battle_modal_open() and ((e is InputEventMouseButton and (e as InputEventMouseButton).pressed) or (e is InputEventKey and (e as InputEventKey).pressed)):
		_end_opening()
		if not _is_escape_key(e) and not (e is InputEventKey and KeyBindings.event_matches(e as InputEventKey, &"vs_next_ship")):
			handed_t = Time.get_ticks_msec() / 1000.0
			if e is InputEventMouseButton:
				_cancel_gesture()
			get_viewport().set_input_as_handled()
			return
	if _take_kill_press(e):
		get_viewport().set_input_as_handled()
		return
	# Issue 4382: the victory banner is waiting for the last hull to break. A key or a click brings it now.
	if _final_visual_hold and not _battle_modal_open() and not _is_escape_key(e) and ((e is InputEventMouseButton and (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]) or (e is InputEventKey and (e as InputEventKey).pressed and not (e as InputEventKey).echo)):
		_clear_rev_buffer()
		_final_visual_hold = false
		if gfx != null and gfx.has_method("skip_death_slowmo"):
			gfx.skip_death_slowmo()
		if e is InputEventMouseButton:
			_cancel_gesture()
		get_viewport().set_input_as_handled()
		return
	if e is InputEventMouseButton:
		if e.button_index == MOUSE_BUTTON_LEFT and not e.pressed:
			if _board_release and not hud.over_ui(e.position):
				_on_hover(e.position)
				_on_click()
			_board_release = false
			_click_from_pre_plan_press = false
			return
		if e.pressed and hud.over_ui(e.position):
			return
		if e.button_index == MOUSE_BUTTON_LEFT:
			_board_press = true
			_board_press_busy = busy
			_board_press_plan_gen = _plan_press_gen
		cam.handle_input(e)
		return
	if e is InputEventMouseMotion:
		cam.handle_input(e)
		_on_hover(e.position)
		return
	if e is InputEventKey and CamRig.is_pan_key(e):
		# Camera continuous actions and free pan arrows own their keys and never also issue a battle order.
		get_viewport().set_input_as_handled()
		return
	if e is InputEventKey and (e as InputEventKey).pressed and not (e as InputEventKey).echo:
		_on_key_event(e as InputEventKey)


func _on_key(k: int) -> void:
	if _opening_live:
		_end_opening()
	else:
		opening = false   # synthetic key dispatch bypasses _unhandled_input
	var ev := InputEventKey.new()
	ev.keycode = k as Key
	ev.pressed = true
	_on_key_event(ev)


func _on_key_event(e: InputEventKey) -> void:
	if _orders_paused() or _rules_halt_shown or e == null:
		return
	if hud != null and is_instance_valid(hud) and is_instance_valid(hud.get("key_bindings_drawer")):
		return
	var k := int(e.keycode) if e.keycode != KEY_NONE else int(e.physical_keycode)
	if k == KEY_ESCAPE:
		_clear_rev_buffer()
	if is_instance_valid(hud.get("menu")):
		# issue 1559 item 1: the menu is modal. Its own buttons take Enter, Space and the arrows; only Esc reaches the
		# battle (it closes the menu). No order key (B, X, G, C, Q, E, 1 to 6, Backspace) acts behind it.
		if k == KEY_ESCAPE:
			sfx.play("ui_cancel")
			hud.hide_menu()
		return
	if hud.get("endcard") != null:
		return
	if k == KEY_ESCAPE and _cinematic_mode:
		sfx.play("ui_cancel")
		_set_cinematic(false)
		return
	if k == KEY_ESCAPE:
		if hud is HUD and is_instance_valid(hud.plan_card) and hud.plan_card.visible and hud.handle_escape():
			return
		if hud.get("log_open") == true and hud.get("_log_follow_folded") != true:
			sfx.play("ui_cancel")
			hud.toggle_log()
			return
		if hud.get("legend_open") == true:
			sfx.play("ui_cancel")
			hud.toggle_legend()
			return
	if ended:
		# During the victory beat, Esc can still open the menu after closing the overlays,
		# and Tactical grid can still toggle (matching board.gd before InputMap routing).
		if k == KEY_ESCAPE:
			_open_menu()
		elif KeyBindings.event_matches(e, &"vs_tactical_grid"):
			if board != null and board.fills != null and board.fills.visible and BL.current() == "cine" and not ModalFocus.any_open():
				board.toggle_tactical_grid()
		return
	if is_instance_valid(hud.get("ask_panel")):
		# issue 529: a tree prompt is open; its number keys answer it, nothing else acts until it is answered
		var a: Dictionary = V.get("ask") if V.get("ask") is Dictionary else {}
		var opts: Array = a.get("opts", [])
		var i := ask_option_index(e)
		if i >= 0 and i < opts.size():
			_on_action("ask", str(opts[i].get("id", "")))
		return
	if k == KEY_F8 and BL.developer_enabled() and not ModalFocus.any_open():
		if board != null and board.fills != null and board.fills.visible:
			BL.next()
			board.apply_look(true)
			get_viewport().set_input_as_handled()
		return
	if k == KEY_ESCAPE:
		_cancel_step("esc")
	elif KeyBindings.is_smart_space(e):
		_tip_note_player_action()
		_on_smart_space()
	else:
		var act := KeyBindings.match_pressed(e, KeyBindings.BATTLE_ORDER_ACTIONS)
		if act != &"":
			_tip_note_player_action()
			_on_battle_action(act)


# Issue 4320 (Ryan, Dec 22 2026: "it should be enter or space to confirm"): Space confirms whatever is planned, aimed or
# armed, as Enter does, and ends the ship only when nothing is. What it does is settled here, at the press: an order still
# waiting on the threat worker counts as planned, so a queued Space can never turn into an End ship on replay.
func _on_smart_space() -> void:
	if KeyBindings.is_typing(self):
		return
	_clear_rev_buffer()
	if _cinematic_mode and not busy and api.phase == "player":
		_cinematic_note()   # as for any order key, whatever is armed or being aimed (issue 4407)
		return
	var state := _sync_input_state()
	if state == InputState.MODE_TARGETING and mode != "ram" and not busy and api.phase == "player" and not _inputs_waiting():
		_blocked_by_open_plan()   # a blast, a jump or a wing order still needs its hex or ship: say so
	elif busy or api.phase == "enemy" or state != InputState.IDLE or armed >= 0 or _command_armed() or not _threat_inputs.all(_only_turns_preview):
		_on_battle_action(&"vs_confirm")
	elif _command_lapsed():
		# Issue 4328: this Space was meant for the Command, a moment too late. It says so and gives no order. The hand-over
		# clock starts here as well, so a double tap cannot end the ship either.
		cmd_armed_t = -9.0
		handed_t = Time.get_ticks_msec() / 1000.0
		hud.toast("%s was not given in time. Press %s to ready it again." % [_command_label(), KeyBindings.key_label(&"vs_command")])
		_refresh_ui()
	else:
		_on_battle_action(&"vs_end_ship")


# A waiting Q or E over a blue hex plans nothing, so it leaves Space nothing to confirm.
static func _only_turns_preview(input: Callable) -> bool:
	return not _is_auto_end(input) and str(input.get_bound_arguments().back().get("turn", {}).get("kind", "")) == "hover"


func _command_armed() -> bool:
	return Time.get_ticks_msec() / 1000.0 - cmd_armed_t <= 3.0 and api != null and api.has_method("can_command") and api.can_command()


# Armed, never given and never cancelled, and its 3 seconds are up. select() and every cancel clear cmd_armed_t.
func _command_lapsed() -> bool:
	return cmd_armed_t > -8.0 and not _command_armed() and api != null and api.has_method("can_command") and api.can_command()


# Issue 4256 (Playtest 7 note 006, roadmap 4255 item 10): which prompt option a key picks, or -1. The sheet numbers every
# option (ledger.gd), but only the raw 1 to 3 keys answered. Issue 4328: the printed number always wins, on the row or the
# keypad, whatever the player has bound to it. Any other key bound to Weapon N (Key Bindings) still picks option N.
const ASK_DIGITS := [KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9]
const ASK_PAD := [KEY_KP_1, KEY_KP_2, KEY_KP_3, KEY_KP_4, KEY_KP_5, KEY_KP_6, KEY_KP_7, KEY_KP_8, KEY_KP_9]
static func ask_option_index(e: InputEventKey) -> int:
	if e == null or not e.pressed or e.echo:
		return -1
	if e.ctrl_pressed or e.alt_pressed or e.meta_pressed:
		return -1
	var k := int(e.keycode) if e.keycode != KEY_NONE else int(e.physical_keycode)
	var i := maxi(ASK_DIGITS.find(k), ASK_PAD.find(k))
	if i >= 0:
		return i
	var act := KeyBindings.match_pressed(e, KeyBindings.WEAPON_ACTIONS)
	return KeyBindings.WEAPON_ACTIONS.find(act if act != &"" else KeyBindings.action_for_key(k))


# Esc, quick right-click and Cancel cleanly drop targeting modes or open plans (no invisible armed fire left behind).
# When there is anything to take back, on the screen or still waiting, the whole waiting line goes first, so that nothing in it
# can act on what the player does next. When there is nothing, Esc opens the menu and the line waits behind it.
func _cancel_step(why: String) -> void:
	_clear_rev_buffer()
	var waits := why != "click" and _cancellable_waits()
	if why != "click" and _can_cancel():
		_clear_queued_inputs("cancel")
	cmd_armed_t = -9.0
	if mode != "":
		mode = ""
		_sync_input_state()
	elif wing_sel != "":
		wing_sel = ""
		_sync_input_state()
		hud.toast("Wing order cancelled.")
	elif plan != null or target != "" or not aims.is_empty() or atk != null:
		_cancel(why)
		return
	elif _close_pin_only():
		return
	elif armed >= 0 and why in ["esc", "rmb"]:
		armed = -1
	elif inspect != "" and why in ["esc", "rmb"]:
		inspect = ""
	elif waits:
		pass   # the line was all there was to take back
	elif why == "esc":
		_open_menu()
		return
	else:
		_sync_input_state()
		_refresh_ui()
		return
	if sfx != null:
		sfx.play("ui_cancel")
	_refresh_ui()


# turn is only for a Q or E that waited: what it was pressed on (_turn_press).
func _on_battle_action(action: StringName, turn = null) -> void:
	if _rules_halt_shown or ended or hud == null or not is_instance_valid(hud):
		return
	if is_instance_valid(hud.get("menu")) or is_instance_valid(hud.get("key_bindings_drawer")) or hud.get("endcard") != null or is_instance_valid(hud.get("ask_panel")):
		_clear_rev_buffer()
		return
	if action == &"vs_cinematic_mode":
		_clear_rev_buffer()
		_set_cinematic(not _cinematic_mode)
		return
	if action in [&"vs_confirm", &"vs_end_ship"] and (busy or api.phase == "enemy"):
		_clear_rev_buffer()
		# B2: Confirm or End ship hurries the rest of the enemy's turn (presentation only)
		skip = true
		handed_t = Time.get_ticks_msec() / 1000.0
		speed = _action_speed({}, "hurry", speed, true)
		if gfx != null and gfx.has_method("hurry_death"):
			gfx.hurry_death()
		return
	if _cinematic_mode and not str(action).begins_with("vs_cam_"):
		_clear_rev_buffer()
		_cinematic_note()   # no order is given with the board's marks and the deck out of sight
		return
	if action in [&"vs_confirm", &"vs_end_ship", &"vs_undo", &"vs_brace", &"vs_ability", &"vs_ram", &"vs_command"] or action in KeyBindings.WEAPON_ACTIONS:
		_clear_rev_buffer()
	if busy:
		if action == &"vs_turn_left":
			_buffer_reversible_rotate(-1)
			return
		if action == &"vs_turn_right":
			_buffer_reversible_rotate(1)
			return
		if action in [&"vs_undo", &"vs_brace", &"vs_ability", &"vs_ram", &"vs_command"]:
			return
	if action in [&"vs_turn_left", &"vs_turn_right"]:
		_clear_rev_buffer()
	if action == &"vs_confirm" and (wing_sel != "" or mode not in ["", "ram"]) and not _inputs_waiting():
		return   # a targeting prompt cannot queue the underlying plan. Behind older orders this is asked at its turn.
	if action in [&"vs_end_ship", &"vs_confirm", &"vs_turn_left", &"vs_turn_right", &"vs_undo", &"vs_brace", &"vs_ram", &"vs_ability"]:
		if action != &"vs_end_ship" and _command_lapsed():
			cmd_armed_t = -9.0   # issue 4328: another order since, so the next Space is about this ship again
		# Keep the handover guard and open-plan guard at keypress time, so an early or blocked End ship never queues or replays.
		if action == &"vs_end_ship":
			if not _replaying_inputs and _just_handed():
				return
			if _blocked_by_open_plan():
				return
		elif action == &"vs_confirm" and (_sync_input_state() != InputState.IDLE or _command_armed() or not _threat_inputs.is_empty()):
			handed_t = Time.get_ticks_msec() / 1000.0   # issue 4320: a double tap on the confirm never ends the next ship
		if turn == null and action in [&"vs_turn_left", &"vs_turn_right"]:
			turn = _turn_press()
		if _queue_threat_input(_on_battle_action.bind(action, turn), true, {} if turn == null else turn):
			return
	elif _inputs_waiting() and (action == &"vs_command" or action in KeyBindings.WEAPON_ACTIONS) and _queue_threat_input(_on_battle_action.bind(action)):
		return
	match action:
		&"vs_cam_skip":
			_skip_current_camera_kind()
		&"vs_next_ship":   # default KEY_TAB:
			_next_ship()
		&"vs_confirm":
			# F1: Confirm plays what is planned (the move, the fire, the attack-move, an armed ram); it never ends a ship
			if mode == "ram":
				_ram_commit()
			elif plan != null or target != "" or not aims.is_empty():
				_confirm()
			elif _command_armed() and _can_act():
				_on_action("command", null)
			elif armed >= 0 and _can_act():
				hud.toast("No target aimed.")
			elif _can_act():
				hud.toast("Nothing planned. %s ends the ship." % KeyBindings.end_ship_keys())
		&"vs_end_ship":
			_end_ship("space")
		&"vs_cam_topdown":
			cam.toggle_top()
		&"vs_cam_reset":
			cam.reset_view(true)
		&"vs_cam_focus":
			if sel != "":
				_on_manual_camera()
				cam.focus(_pos(sel))
				if not opening and not busy and not ended and not bot and not showcase and api != null and api.phase == "player" and VU.get(sel, {}).get("side", "") == "player":
					_frame_pair(sel, target)
		&"vs_threat_map":
			threat_on = not threat_on
			_refresh_ui()
		&"vs_firing_arcs":
			arcs_on = not arcs_on
			_refresh_ui()
		&"vs_tactical_grid":
			if board != null and board.fills != null and board.fills.visible and BL.current() == "cine" and not ModalFocus.any_open():
				board.toggle_tactical_grid()
		&"vs_battle_log":
			hud.toggle_log()
			_frame_planning()
		&"vs_command":
			if api.has_method("can_command") and api.phase == "player" and not busy and _api_join():
				if api.can_command():
					_on_action("command", null)   # #271 (ui_spec.md follow-up G): Command gets its key
				else:
					hud.toast(_command_refusal())
		&"vs_undo":
			_undo("backspace")   # issue 1450: take the last move or turn back, until the ship fires
		&"vs_turn_left":
			_rotate(-1, turn)
		&"vs_turn_right":
			_rotate(1, turn)
		&"vs_brace":
			_order("brace")
		&"vs_ability":
			_ability_key()
		&"vs_ram":
			_ram_press()
		&"vs_weapon_1":
			_arm(0, true)
		&"vs_weapon_2":
			_arm(1, true)
		&"vs_weapon_3":
			_arm(2, true)
		&"vs_weapon_4":
			_arm(3, true)
		&"vs_weapon_5":
			_arm(4, true)
		&"vs_weapon_6":
			_arm(5, true)


# Issue 4054 B4: the ship's own ability (Focus fire and the others) answers H, so it never shares F with the camera focus.
# It takes the same path as its order button and only when that button is lit.
func _ability_key() -> void:
	if not _ship_can_order():
		return
	if _ability_lit(_ui(sel)):
		_on_action("ability", null)
	else:
		hud.toast(_ability_refusal(_sel_unit()))


func _ability_lit(ui: Dictionary) -> bool:
	var u := _sel_unit()
	return not u.is_empty() and u.get("ab") != null and str(u["ab"]) != "launch" and int(_z0(u.get("abCd"))) <= 0 \
		and bool(ui.get("ability", {}).get("useful", false))


func _arm(i: int, from_hotkey := false) -> void:
	if _in_targeting_mode():
		return
	var u := _sel_unit()
	if u.is_empty() or i >= (u["weapons"] as Array).size():
		return
	# Artoo on PR 1873: flak never fires at a ship (rules canFire), so it is never armed, not even under a planned shot
	# (an armed flak would outlive the plan when Esc cancels it). With a shot planned the key still says the plan keeps
	# its guns (armed_preview_test).
	if str(u["weapons"][i].get("kind", "")) == "flak":
		hud.toast("Planned shot keeps its guns. Cancel the plan to change weapons." if from_hotkey and atk != null \
			else "Point defense fires on its own at incoming torpedoes and Wings.")
		return
	armed = -1 if armed == i else i
	sfx.play("ui_click")
	_refresh_ui()
	if from_hotkey and atk != null:
		hud.toast("Planned shot keeps its guns. Cancel the plan to change weapons.")


# Issue 4128: toggle an individual weapon in or out of the currently aimed volley on `target` (undoable via Backspace).
# Returns true when the weapon belonged to `target`'s bearing set (handled), false if the gun cannot bear on `target`.
func _toggle_aim_weapon(wi: int) -> bool:
	if _in_targeting_mode() or not _can_act() or not _usable(_sel_unit()) or atk != null or target == "" or not _aimed(target):
		return false
	var u := _sel_unit()
	if wi < 0 or wi >= (u["weapons"] as Array).size() or str(u["weapons"][wi].get("kind", "")) == "flak":
		return false
	var idx := -1
	for ai in aims.size():
		if str(aims[ai]["tid"]) == target:
			idx = ai
			break
	if idx < 0:
		return false
	var guns: Array = aims[idx]["guns"]
	if wi in guns:
		if guns.size() <= 1:
			hud.toast("Keep at least one gun in the volley, or press Esc to cancel.")
			return true
		_plan_step()
		var next_guns := guns.duplicate()
		next_guns.erase(wi)
		aims[idx]["guns"] = next_guns
		if sfx != null:
			sfx.play("ui_click")
		_sync_input_state()
		_refresh_ui()
		return true
	var can_add := wi in _firing_set(target, true, [wi])
	if not can_add:
		return false
	_plan_step()
	var added := guns.duplicate()
	added.append(wi)
	added.sort()
	aims[idx]["guns"] = added
	if sfx != null:
		sfx.play("ui_click")
	_sync_input_state()
	_refresh_ui()
	return true


# What Q or E turns, read at the press: the planned move, the preview on the blue hex under the pointer, or the ship in place.
# While a press waits for the threat worker the pointer can move on, Cinematic view can put the hex out and Esc can take the
# plan away, so the press keeps this and _turn_stands checks it when it plays (Astra on PR 4412).
func _turn_press() -> Dictionary:
	var over_panel: bool = _ptr_pos.x >= 0.0 and _ptr_pos.y >= 0.0 and is_instance_valid(hud) and hud.over_ui(_ptr_pos)
	var turn := _turn_on(Vector2i(99999, 99999) if over_panel else hover)
	turn["cut"] = _turn_cut
	return turn


# under: the hex the pointer was on at the press
func _turn_on(under: Vector2i) -> Dictionary:
	var turn := {"under": under, "kind": "self", "at": "", "mode": mode, "wing": wing_sel}
	if plan != null and not plan.has("rot"):
		turn.merge({"kind": "plan", "at": plan_k}, true)
	elif plan == null and mode == "" and wing_sel == "" and not _aim_holds_hover() and _blue_hex(under) != "":
		turn.merge({"kind": "hover", "at": _blue_hex(under)}, true)
	return turn


func _own_hex() -> String:
	var u := _sel_unit()
	return "" if u.is_empty() else board.key(u["q"], u["r"])


# A hex the ship that is up can move to, as a key. "" for any other, its own among them.
func _blue_hex(at: Vector2i) -> String:
	var k: String = board.key(at.x, at.y)
	return k if reach_alt.has(k) and k != _own_hex() else ""


var _turn_cut := 0   # goes up with every cancel and ship switch (_clear_queued_inputs): a Q or E pressed before one is void


func _turn_stands(turn: Dictionary) -> bool:
	if turn.is_empty() or int(turn["cut"]) != _turn_cut or str(turn["mode"]) != mode or str(turn["wing"]) != wing_sel:
		return false
	match str(turn["kind"]):
		"plan": return plan != null and plan_k == str(turn["at"])
		"hover": return plan == null and not _aim_holds_hover() and reach_map.has(turn["at"]) and _own_hex() != str(turn["at"])
	return plan == null or plan.has("rot")   # the ship's own turn goes on from an earlier one, never from a move


func _rotate(d: int, turn = null) -> void:
	if _in_targeting_mode():
		return
	var u := _sel_unit()
	if not _can_act() or u.is_empty():
		return
	if not _usable(u):
		return
	# Issue 1589: a turn in place is planned too. The ghost turns on the ship's own hex; nothing reaches the rules until the
	# commit, which turns the ship with the rules' own rotate (as Q/E always did: a skill's free turn and a free pivot are
	# spent there, not here), then fires.
	var own := _own_hex()
	if turn == null:
		turn = _turn_press()
	if not _turn_stands(turn):
		return   # what it was pressed on is gone: drop it, and turn nothing else instead
	if turn["kind"] == "self" and atk == null:
		var rot: int = (int(plan["rot"]) if plan != null else 0) + d
		if rot > 3: rot -= 6
		if rot < -3: rot += 6
		if rot != 0 and not _turns_ok(rot):
			hud.toast("No room to turn: the bow would swing into a ship, terrain or the edge." if _turn_no_room else "This ship has used all its turns." if absi(rot) == 1 else "It cannot turn that far in place this activation (it would stop at the middle heading).")
			return
		_plan_step()
		plan = null if rot == 0 else {"q": int(u["q"]), "r": int(u["r"]), "f": posmod(int(u["facing"]) + rot, 6), "cost": 0, "t": absi(rot), "path": [], "rot": rot}
		plan_k = "" if rot == 0 else own
		_plan_press_gen += 1
		_aims_check()
		plog.note("plans")
		sfx.play("ui_click")
		_refresh_ui()
		return
	if turn["kind"] == "plan" and reach_alt.has(plan_k):
		# F1: turning a planned move: the next facing the planned hex can be reached in (nothing is sent to the rules)
		var alts: Array = reach_alt[plan_k]
		var i := maxi(0, alts.find(plan))
		_plan_step()
		plan = alts[posmod(i + (1 if d > 0 else -1), alts.size())]
		_plan_press_gen += 1
		_aims_check()
		_press_click()
		_refresh_ui()
		return
	if turn["kind"] == "hover":
		# turning the preview on a hovered hex: pick the next facing that hex can be reached in
		var hk: String = turn["at"]
		hover_pick[hk] = int(hover_pick.get(hk, _alt_index(hk))) + (1 if d > 0 else -1 + reach_alt[hk].size())
		_press_click()
		_overlay()
		if is_instance_valid(hud) and hud.tip != null and hud.tip.visible: _sync_ship_hover(_hover_uid, _ptr_pos if _ptr_pos.x >= 0.0 else hud._tip_at, false, false)
		return
	# Issue 1589 (Codex on PR 1643, run 2): Q/E never send anything to the rules. With a Burn and fire planned the rules
	# pick its stop and facing, so the ghost stays as it is.
	if atk != null:
		hud.toast("Burn and fire picks its own stop and facing. Click a blue hex to plan the move yourself, or %s." % KeyBindings.key_label(&"vs_undo"))


# Issue 1589: the rules check turn costs, bow room and whether the activation can continue between steps.
var _turn_no_room := false   # R497: set when the last _turns_ok refusal was a two-hex ship's bow with no room to swing


func _turns_ok(rot: int) -> bool:
	_turn_no_room = false
	if not _api_join():
		return false
	var ru = api.unit(sel)
	if ru == null:
		return false
	var R = _R()
	var problem = R.turnPlan(ru, rot)
	_turn_no_room = problem == R.TurnPlan.NO_ROOM
	return problem == R.TurnPlan.OK


func _alt_index(hk: String) -> int:
	var st = reach_map[hk]
	var alts: Array = reach_alt[hk]
	return maxi(0, alts.find(st))


func _order(o: String) -> void:
	if _in_targeting_mode():
		return
	# canOrder checks Brace conditions but ignores activation. Reject a spent card before closing the ready ship's log.
	if sel == "" or not _can_act() or not _usable(_sel_unit()):
		return
	var id := sel
	if not bool(_ui(id).get("orders", {}).get(o, false)):
		hud.toast("Can't brace after firing." if _sel_unit().get("fired", false) else "This ship can't brace now.")
		return
	_plan_clear()
	_exit_targeting_mode()
	plog.act(o)
	if o == "brace":
		plog.close("brace")
	_cmd(func(): return api.order(id, o))


func _next_ship(how := "tab") -> void:
	var act := _active_id()
	if act != "":
		if _buffer_reversible_next_ship(how):
			return
		_clear_rev_buffer()
		hud.toast("Finish the %s first (%s ends it)." % [_name(act), KeyBindings.end_ship_keys()])
		return
	_clear_rev_buffer()
	var mine := _ready_ships()
	if mine.is_empty():
		return
	var i := mine.find(sel)
	var nid: String = mine[(i + 1) % mine.size()]
	if nid == sel:
		hud.toast("No other ship is ready this round.")
		return
	_tip_retire_seen("fired", "next_ship")
	select(nid, how)
	up_idx = _fleet_index(nid)
	_mark_handover()


# Two picks can replay in the same millisecond, even returning to the original ship.
func _mark_handover() -> void:
	_handover_gen += 1
	handed_t = Time.get_ticks_msec() / 1000.0


# your ships that can still act this round, in fleet-list order
func _ready_ships() -> Array:
	var out: Array = []
	for u in V.get("units", []):
		if _usable(u) and not u["squadron"]:
			out.append(u["id"])
	return out


func _fleet_index(id: String) -> int:
	var n := 0
	for u in V.get("units", []):
		if u["side"] == "player" and not u["squadron"]:
			if u["id"] == id:
				return n
			n += 1
	return -1


func _active_id() -> String:
	for u in V.get("units", []):
		if u["active"]:
			return str(u["id"])
	return ""


# Issue 4128 (#009): End ship must never silently skip the ship's turn while a plan, fire confirm or targeting mode is open.
func _blocked_by_open_plan() -> bool:
	if _sync_input_state() == InputState.IDLE:
		return false
	if sfx != null:
		sfx.play("ui_refuse")
	if input_state == InputState.MODE_TARGETING:
		hud.toast("Pick a target, or cancel (Esc).")
	else:
		hud.toast("Confirm (%s) or cancel (Esc) first." % KeyBindings.confirm_keys())
	return true


# End ship (Space, the card's button, the top bar): the ship that is up stops (it holds position if it did nothing)
# Issue 4530 (Ryan): the card's button refuses with a plan, an aim or a targeting mode open, as the key does. A ship that ends
# by itself ("nothing_left") is no press, so it goes on.
func _end_ship(how: String) -> void:
	var pressed := how != "nothing_left"
	if pressed and _blocked_by_open_plan():
		return
	if _queue_threat_input(_end_ship.bind(how)):
		return
	if not _can_act():
		return
	# Issue 4128 (#009): retain replay guard in case a queued End ship resumes after a plan or targeting mode opens.
	if pressed and _blocked_by_open_plan():
		return
	var active := _active_id()
	var id := sel
	if active == "" and not _usable(_sel_unit()):
		# issue 3141: the card can show a ship that is done (a fleet list pick) or nothing at all. End still ends the ship
		# that is up, and with no ship up it does nothing: it never passes with no ship ended (a free enemy step, a second turn).
		id = _up_ship()
		if id == "":
			hud.toast("Pick one of your ready ships first.")
			return
	_tip_retire_seen("fired", "end_ship")
	# Issue 4530: clear the card before the command goes out. With no enemy left to act the command plays out at once and hands
	# over the next ship before _cmd returns, so clearing afterwards would drop that ship.
	sel = ""
	armed = -1
	mode = ""
	wing_sel = ""
	cmd_armed_t = -9.0
	_plan_clear()
	if active == "" and id != "":
		plog.close(how if plog.has_acted() else how + "_pass")
		_cmd(func(): api.end_activation(id); return true)
	else:
		plog.close(how)
		_cmd(func(): api.end_activation(); return true)
	sfx.play("ui_confirm")


# A ship cannot be ended in its first half second: that press was a double tap or a double click meant for the ship before it.
func _just_handed() -> bool:
	return Time.get_ticks_msec() / 1000.0 - handed_t <= 0.5


# issue 3141: the ship that is up when the card shows another one: the play log's open entry. With none, no ship is up.
func _up_ship() -> String:
	var open := plog.open_for()
	return open if open != "" and _usable(VU.get(open, {})) else ""


# Issue 1450 (Ryan, Nov 21 2026, R376): Backspace or the Undo move button takes the ship's last move or turn back. The rules
# allow it only while nothing else has happened since (no shot, ram, ability, order, Command or dice: view undo).
# Each press takes back one; after the first move is undone the ship is free again and another may go first.
func _undo(how: String) -> void:
	if _queue_threat_input(_undo.bind(how)):
		return
	if not _can_act() or _in_targeting_mode():
		return
	# issue 1589: while a plan is open, Backspace takes back its last step (a target, a turn or a move); nothing reaches the
	# rules. With no plan open it takes back a move the rules already made, as R376 says.
	if not plan_steps.is_empty():
		_plan_back()
		return
	if not api.has_method("undo"):
		return
	var id := _active_id()
	if id == "":
		id = sel
	var u: Dictionary = VU.get(id, {})
	if u.is_empty() or not bool(u.get("undo", false)):
		if how == "backspace" and not u.is_empty() and u["side"] == "player":
			hud.toast("Nothing to undo. A move can be taken back only until the ship fires, rams or uses an ability.")
		return
	_plan_clear()
	armed = -1
	mode = ""
	if _cmd(func(): return api.undo(id)):
		plog.act("undo", {"how": how})
		sfx.play("ui_cancel")
		sel = id   # the undo event has cleared the blue hexes, and the refresh inside _cmd has filled them again (issue 4530)


func _ray_hex(p: Vector2, plate_hover := false) -> Vector2i:
	# Hex abilities read the board plane. Ship orders first read the hull the player can see, even mid-glide.
	if mode not in ["nova", "blink"]:
		var hull := _drawn_hull_hex(p, plate_hover)
		if hull.x != 99999:
			return hull
	var o: Vector3 = cam.project_ray_origin(p)
	var d: Vector3 = cam.project_ray_normal(p)
	if absf(d.y) < 1e-4:
		return Vector2i(99999, 99999)
	var t := -o.y / d.y
	if t < 0:
		return Vector2i(99999, 99999)
	var h: Vector2i = board.world_hex(o + d * t)
	return h if board.on_board(h.x, h.y) or (board.blocker_visuals != null and board.blocker_visuals.visuals.has(board.key(h.x, h.y))) else Vector2i(99999, 99999)


var _hover_uid := ""


# Refs #2819. The foreground hull wins where pick regions overlap. Only use the nearest centre line
# for forgiving clicks outside the hulls, including a wing's wider patrol radius.
func _drawn_hull_hex(p: Vector2, plate_hover := false) -> Vector2i:
	var best := Vector2i(99999, 99999)
	var best_on_hull := false
	var best_px := 2147483647
	var best_depth := INF
	for id in views:
		var sv: ShipView = views[id]
		if not is_instance_valid(sv) or sv.dead or not sv.is_visible_in_tree() or not VU.has(id):
			continue
		var u: Dictionary = VU[id]
		# The plate pass repeats this pick even for a stationary pointer. Reuse only
		# clear misses on the same projection. Clicks and close calls stay exact.
		var pc: PlateProjection = _plate_proj_cache.get(id) if plate_hover else null
		var wing := bool(u.get("squadron", false))
		if pc != null and pc.miss == p and pc.wing == wing and pc.current(sv, _plate_cam_gen):
			pc.checked_pass = _plate_pass
			continue
		var c := sv.visual_position()
		if cam.is_position_behind(c):
			continue
		var sc: Vector2 = cam.unproject_position(c)
		var nearest := sc
		if not wing:
			var axis := _hull_half_axis(sv) * 0.72
			if not cam.is_position_behind(c + axis) and not cam.is_position_behind(c - axis):
				var bow: Vector2 = cam.unproject_position(c + axis)
				var stern: Vector2 = cam.unproject_position(c - axis)
				if not bow.is_equal_approx(stern):
					nearest = Geometry2D.get_closest_point_to_segment(p, bow, stern)
		# The wider click margin is not solid hull. Use the narrow hull body or a craft-sized
		# wing centre for depth picking, not the full beam allowance or the patrol radius.
		var pixels_per_unit := sc.distance_to(cam.unproject_position(c + cam.global_basis.x))
		var body := (sv.L * 0.5 if wing else minf(sv.half_w, sv.L * 0.15)) * sv._rest_k
		var reach := 5.0 if wing else clampf(sv.half_w, sv.L * 0.10, sv.L * 0.20) * sv._rest_k
		var d := p.distance_to(nearest)
		var margin := d - maxf(4.0, reach * pixels_per_unit)
		if margin > 0.0:
			if pc != null and margin > 2.0 + pixels_per_unit * (0.08 + sv.L * sv._rest_k * 0.02):
				pc.miss = p
				pc.wing = wing
			continue
		var on_hull := d <= body * pixels_per_unit
		var px := roundi(d)
		var depth: float = -cam.to_local(c).z
		if on_hull:
			if best_on_hull and depth >= best_depth:
				continue
		elif best_on_hull or px > best_px or (px == best_px and depth >= best_depth):
			continue
		best_on_hull = on_hull
		best_px = px
		best_depth = depth
		best = Vector2i(int(u["q"]), int(u["r"]))
	return best


func _hull_half_axis(sv: ShipView) -> Vector3:
	var pivot := sv.hull_pivot.basis if is_instance_valid(sv.hull_pivot) else Basis.IDENTITY
	return (sv.global_basis * pivot * Basis(Vector3.UP, sv._rest_y)).x * sv.L * sv._rest_k * 0.5


func _on_hover(p: Vector2) -> void:
	if _rules_halt_shown: return
	_ptr_pos = p   # kept in Cinematic view too: a click held through it puts the hover back where the pointer is now
	if ended or _cinematic_mode:   # issue 4407: nothing on the board answers the pointer over a result or in Cinematic view
		_clear_board_hover()
		return
	# issue 1433: a pointer handler never waits on a worker (see the rules client above)
	_ptr_depth += 1
	var over_ui_now: bool = is_instance_valid(hud) and hud.over_ui(p)
	if over_ui_now:
		_clear_board_hover()
		_ptr_depth -= 1
		return
	var h := _ray_hex(p)
	var hu := _unit_at(h.x, h.y)
	var hid := str(hu["id"]) if not hu.is_empty() else ""
	var locked := _move_hover_locked(p)
	var hex_changed := h != hover
	if hex_changed:
		hover = h
		if locked:
			# Issue 4128 (#011): freeze board move-hover while confirming or pinned so arrow, path_line,
			# REACH_HOT and _ghost_threat never chase the pointer or shove the target card.
			board.set_hover(h.x, h.y) if hid != "" else board.set_hover(99999, 99999)
			if is_instance_valid(arrow) and arrow.visible:
				_overlay()
		else:
			board.set_hover(h.x, h.y)
			_overlay()
	var uid_changed := hid != _hover_uid
	if uid_changed:
		# issue 1582: the hovered hull's drop-line brightens
		if views.has(_hover_uid) and is_instance_valid(views[_hover_uid]):
			views[_hover_uid].set_hot(false)
		if views.has(hid) and is_instance_valid(views[hid]):
			views[hid].set_hot(true)
		_hover_uid = hid
		_sync_target_silhouette()
	if uid_changed and api != null and api.phase == "player" and not busy and target == "" and sel != "":
		if _api_free():
			hud.set_panel(_panel_info())
			hud.set_target(_target_info())
		else:
			_ptr_stale = true
	_sync_ship_hover(hid, p, false, uid_changed or hex_changed)
	_ptr_depth -= 1


# Pointer motion, a keyboard change of order and a worker publication all use the same readout.
# Ram and board keep their damage / odds forecasts alongside the short order verb.
func _sync_ship_hover(uid: String, point: Vector2, over_card := false, refresh := true) -> void:
	if over_card or ended or _cinematic_mode:
		_hud_clear_hover_ship()
		hud.show_tip("", Vector2.ZERO)
		return
	if not _api_free():
		_ptr_stale = true
		if is_instance_valid(hud) and hud.has_method("hide_tip"): hud.hide_tip()
		return
	if uid != "" and _can_act() and sel != "" and mode in ["", "ram"]:
		var card = hud.get("target_card")
		if refresh or card == null or str(card.hover_data.get("id", "")) != uid:
			_hud_set_hover_ship(_hover_ship_info(uid), _ship_screen_pos(uid), _ship_keepout_box(uid))
	else:
		_hud_clear_hover_ship()
	var tip_card: Dictionary = {}; var bb: String = ""
	if not (uid != "" and mode == ""): _tip_out = tip_card; bb = _tip(); _tip_out = null
	if tip_card.is_empty(): hud.show_tip(bb, point)
	else: hud.show_tip_card(bb, point, tip_card)


func _on_click() -> void:
	if _orders_paused() or _rules_halt_shown: return
	if _cinematic_mode:
		_cinematic_note()
		return
	if hud.ask_panel != null and is_instance_valid(hud.ask_panel):
		return   # issue 529: a tree prompt is open; answer it first
	if (_threat_busy or _inputs_waiting()) and not busy and not warming and not ended and not ending and not retiring and api != null and api.phase == "player" \
			and (_worker_owns_rules() or _inputs_waiting()):
		_clear_rev_buffer()
		# Keep the click, an off-board cancel too when something is open or an older order may open it, until the threat map lands
		# (issues 1433, 3934). A double click on one hex counts once.
		var has_cancel := plan != null or target != "" or not aims.is_empty() \
			or _pinned_uid != "" or _hud_is_target_pinned() or inspect != "" or mode != "" or wing_sel != ""
		var twice: bool = _click_fits(_click_q) and _click_q["hex"] == hover \
			and bool(_click_q.get("from_pre_plan", false)) == _click_from_pre_plan_press \
			and not _threat_inputs.is_empty() and _threat_inputs.back().get_method() == &"_click_replay"
		if not twice and (hover.x != 99999 or has_cancel or _inputs_waiting()):
			_click_q = {"hex": hover, "gen": _gen, "from_pre_plan": _click_from_pre_plan_press}
			_click_q.merge(_click_on())
			_pressed.append(_click_q)
			_threat_inputs.append(_click_replay.bind(_click_q))
		return
	if busy:
		if not _buffer_reversible_click():
			_clear_rev_buffer()
		return
	_clear_rev_buffer()
	if not _can_act() or not _api_join():
		return
	_tip_note_player_action()
	if hover.x == 99999:
		# Issue 4212: a click off the board lets go of an armed ability or wing order first, as Esc and the right button do.
		if mode != "" or wing_sel != "":
			_cancel_step("click")
		# Issue 4054 A1: an empty-space click closes only the pinned card and keeps the planned shot.
		elif _close_pin_only():
			pass
		elif plan != null or target != "" or not aims.is_empty():
			_cancel("click")
		elif inspect != "":
			inspect = ""
			sfx.play("ui_cancel")
			_refresh_ui()
		return
	var u := _unit_at(hover.x, hover.y)
	var s := _sel_unit()
	if mode in ["nova", "blink"] and not s.is_empty():
		var m := mode
		var ok := false
		for h in _ability_hexes():
			if int(h["q"]) == hover.x and int(h["r"]) == hover.y:
				ok = true
				break
		mode = ""
		if ok and not _click_from_pre_plan_press:
			var id := sel
			var hx := {"q": hover.x, "r": hover.y}
			plog.act("ability", {"ab": m})
			_cmd(func(): return api.ability(id, {"hex": hx}))
		else:
			_refresh_ui()
		return
	if mode == "ram":
		# issue 1444 & 4128: a click on the rammed ship commits the armed ram; any off-target click cancels ram and stops.
		var rm = _ui(sel).get("ram")
		if rm is Dictionary and not u.is_empty() and str(u["id"]) == str(rm["target"]):
			if _click_from_pre_plan_press:
				return
			_ram_commit()
			return
		_exit_targeting_mode()
		if sfx != null:
			sfx.play("ui_cancel")
		_refresh_ui()
		return
	if wing_sel != "":
		var w := wing_sel
		_exit_targeting_mode()
		if not u.is_empty() and u["id"] != w and not (u["side"] == "player" and u.get("squadron", false)):
			var tid: String = u["id"]
			if api.wing_order(w, tid):
				hud.toast(("%s will strike %s until it is destroyed." if u["side"] == "enemy" else "%s will guard %s, hitting anything that comes near it.") % [_name(w), _name(tid)])
			_update_reach()
		_refresh_ui()
		return
	if not u.is_empty() and u["side"] == "player" and u.get("squadron", false):
		if api.has_method("wing_order"):
			_enter_targeting_mode("", u["id"])
			_refresh_ui()   # retire Fire before the next input
			hud.toast("Wing selected. Click an enemy ship to strike it, or one of your ships to guard it.")
		return
	if not u.is_empty() and u["side"] == "player":
		if u["id"] == sel:
			if plan != null and plan_k == board.key(int(u["q"]), int(u["r"])):
				if _click_from_pre_plan_press:
					return
				_confirm()   # issue 1589: the ghost turned on the ship's own hex; a click on it commits, as on any planned hex
			elif plan != null or target != "" or not aims.is_empty():
				_cancel("click")
			return
		var act := _active_id()
		if act != "" and act != u["id"]:
			# the rules keep the acting ship up until it ends: toggle H6-B pin for the other ship
			var uid := str(u["id"])
			if _pinned_uid == uid:
				_pinned_uid = ""
				inspect = ""
				_hud_unpin_target()
			else:
				_pinned_uid = uid
				inspect = uid
				plog.note("inspects")
				hud.toast("Finish the %s first (%s ends it)." % [_name(act), KeyBindings.end_ship_keys()])
			_refresh_ui()
			return
		if not _usable(u):
			var uid := str(u["id"])
			if _pinned_uid == uid:
				_pinned_uid = ""
				inspect = ""
				_hud_unpin_target()
			else:
				_pinned_uid = uid
				inspect = uid
			_refresh_ui()
			return
		select(u["id"], "pick")
		up_idx = _fleet_index(u["id"])
		_mark_handover()
		return
	if not u.is_empty() and u["side"] == "enemy":
		# Show the odds before committing. Reopening a closed card leaves the whole plan intact.
		var uid := str(u["id"])
		if _pinned_uid == uid:
			if _fire_ready(uid):
				if _click_from_pre_plan_press:
					return
				_confirm()
			else:
				_close_pin_only()
			return
		if _fire_ready(uid):
			_pinned_uid = uid
			target = uid
			inspect = uid
			sfx.play("ui_click")
			_refresh_ui()
			return
		if _usable(s):
			_target(uid)
			return
		_pinned_uid = uid
		inspect = uid
		plog.note("inspects")
		_refresh_ui()
		return
	var hk: String = board.key(hover.x, hover.y)
	if not s.is_empty() and reach_map.has(hk) and _usable(s):
		# F1: the first click plans the move (the ghost); a second click on the same hex, Enter or Move here commits it
		if plan != null and plan_k == hk:
			if _click_from_pre_plan_press:
				return
			_confirm()
			return
		_plan_step()
		plan = _hover_state(hk)
		plan_k = hk
		_plan_press_gen += 1
		if atk != null:
			if _pinned_uid == target: _pinned_uid = ""; _hud_unpin_target(); _sync_pinned_inspect()
			target = ""   # Codex on PR 1643: the Burn and fire target is no pick of the new plan
		atk = null
		_aims_check()   # issue 1589: picks that still bear from the new ghost stay
		plog.note("plans")
		sfx.play("ui_click")
		_refresh_ui()
		return
	if _close_pin_only():
		return   # issue 4054 A1: an empty hex closes only the pinned card; the plan stays
	if plan != null or target != "" or not aims.is_empty():
		_cancel("click")
		return
	if inspect != "":
		inspect = ""
		sfx.play("ui_cancel")
		_refresh_ui()


# An empty click hides the card and keeps the aim. Esc cancels the whole plan.
func _close_pin_only() -> bool:
	if _pinned_uid == "" and not _hud_is_target_pinned():
		return false
	_clear_queued_inputs("cancel")
	var was := _pinned_uid if _pinned_uid != "" else _hud_pinned_target_id()
	_pinned_uid = ""
	if inspect == was:
		inspect = ""   # as the card's own close button does
	_hud_unpin_target()
	sfx.play("ui_cancel")
	_refresh_ui()
	return true


# F1: target an enemy with the ship that is up (no rules call that changes anything)
# Issue 1589: the guns that bear go into the plan as one pick, fired from the ghost when a move is planned. A second enemy
# takes the guns still free. An enemy no gun reaches from here, with nothing planned yet, plans a Burn and fire instead.
func _sync_pinned_inspect() -> void:
	if _pinned_uid != "" and str(VU.get(_pinned_uid, {}).get("side", "")) == "enemy": inspect = _pinned_uid
	elif inspect != "" and str(VU.get(inspect, {}).get("side", "")) == "enemy": inspect = ""


func _target(tid: String) -> void:
	inspect = tid
	plog.note("targets")
	var guns := _firing_set(tid)
	if not guns.is_empty():
		_plan_step()
		_pinned_uid = tid
		atk = null
		aims.append({"tid": tid, "guns": guns})
		target = tid
		armed = -1
		sfx.play("ui_confirm", {"gain": 0.707946})
	elif aims.is_empty():
		# Burn and fire, also over a planned move (Artoo on PR 1643): the ghost goes to the stop the rules pick for this
		# target, as one more step that Backspace takes back
		_plan_step()
		_pinned_uid = tid
		var allow_stationary := plan == null
		plan = null
		plan_k = ""
		_update_target_plan(tid, allow_stationary)
		if target != "":
			_clear_fire_feedback()
			sfx.play("ui_confirm", {"gain": 0.707946})
		else:
			var previous: Dictionary = plan_steps.pop_back()
			plan = previous.plan
			plan_k = previous.k
			target = previous.target
			atk = previous.atk
			_report_no_shot(tid)
	elif _firing_set(tid, false).is_empty():
		_pinned_uid = tid
		_report_no_shot(tid)
	else:
		_pinned_uid = tid
		hud.toast("Every gun that bears on %s is already aimed. %s takes the last pick back." % [_name(tid), KeyBindings.key_label(&"vs_undo")])
	_refresh_ui()
	_frame_planning()


func _report_no_shot(tid: String) -> void:
	# A hovered enemy already gets the reason in its target box. Only toast if that box is showing something else.
	if target == tid or (target == "" and str(_unit_at(hover.x, hover.y).get("id", "")) == tid):
		return
	hud.toast(("No ready gun bears on %s from the planned hex." % _name(tid)) if plan != null else _cant_fire_reason(tid))


func _gun_aimed(i: int) -> bool:
	for a in aims:
		if int(i) in (a["guns"] as Array):
			return true
	return false


func _aimed(tid: String) -> bool:
	for a in aims:
		if str(a["tid"]) == tid:
			return true
	return false


# Issue 4073: the card, click and hover all ask whether confirming would fire at this ship.
# A closed card must be reopened before the ship itself can commit the plan.
func _fire_ready(tid: String) -> bool:
	return tid != "" and mode == "" and wing_sel == "" and _can_act() \
		and (_aimed(tid) or (atk != null and target == tid)) and _usable(_sel_unit())


func _fire_cta(tid: String) -> Dictionary:
	if not _fire_ready(tid):
		return {}
	var verb := _plan_verb()
	var detail := ""
	if atk != null:
		detail = _burn_summary() + " at " + _name(tid) + ".\n"
	elif aims.size() > 1:
		var picks := PackedStringArray()
		for a in aims:
			var count: int = a["guns"].size()
			picks.append("%d gun%s at %s" % [count, "" if count == 1 else "s", _name(a["tid"])])
		detail = ", ".join(picks) + ".\n"
	return {"verb": verb, "tip": "%s (%s)\n%sFire cannot be undone." % [verb, KeyBindings.confirm_keys(), detail]}


# Issue 2033: the priority section of the pick on tid ("" when none is called or tid is not aimed)
func _aim_sec(tid: String) -> String:
	for a in aims:
		if str(a["tid"]) == tid:
			return str(a.get("sec", ""))
	return ""


# Issue 2033: the target bar's priority pick. A click on the called section again (or on "Any") clears it. It changes only
# the plan (one step Backspace takes back); the rules see it at the commit.
func _call_section(sec: String) -> void:
	if target == "" or not _aimed(target) or not _can_act():
		return
	if sec != "" and not _section_ok(target, sec):
		hud.toast("That section is already destroyed.")
		return
	var now := _aim_sec(target)
	var want := "" if sec == now else sec
	if want == now:
		return
	_plan_step()
	for a in aims:
		if str(a["tid"]) == target:
			a["sec"] = want
	plog.note("calls " + (want if want != "" else "none"))
	_press_click()
	_refresh_ui()


func _section_ok(tid: String, sec: String) -> bool:
	return _api_join() and _R().calledOk(api.unit(tid), sec)


# what the plan looked like before this step (Backspace goes back to it)
func _plan_step() -> void:
	plan_steps.append({"plan": plan, "k": plan_k, "target": target, "atk": atk, "aims": aims.duplicate(true), "armed": armed, "pinned": _pinned_uid})


func _plan_back() -> void:
	var s: Dictionary = plan_steps.pop_back()
	plan = s["plan"]
	plan_k = s["k"]
	target = s["target"]
	atk = s["atk"]
	aims = s["aims"]
	armed = int(s["armed"])
	_pinned_uid = str(s.get("pinned", ""))
	_sync_pinned_inspect()
	if _pinned_uid == "":
		_hud_unpin_target()
	_sync_input_state()
	plog.note("steps back")
	if sfx != null:
		sfx.play("ui_cancel")   # issue 4554: the deck's Undo as well as Backspace
	_refresh_ui()


func _plan_clear() -> void:
	if (not _ghost_threat.is_empty() or not _rest_threat.is_empty()) and is_instance_valid(hud) and hud.has_method("set_wave_marks"): hud.set_wave_marks({})
	_ghost_threat = {}; _rest_threat = {}
	_reset_tactics()
	plan = null
	plan_k = ""
	target = ""
	_pinned_uid = ""
	_sync_pinned_inspect()
	atk = null
	aims = []
	plan_steps = []
	_hud_unpin_target()
	_sync_input_state()


# after the ghost moves or turns: keep each pick's guns that still bear from it, and say which picks fell away
func _aims_check() -> void:
	if aims.is_empty():
		return
	var keep: Array = []
	var lost := PackedStringArray()
	var taken: Array = []
	for a in aims:
		var ok: Array = []
		for i in _firing_set(str(a["tid"]), false, [-1]):
			if i in a["guns"] and i not in taken:
				ok.append(i)
		taken.append_array(ok)
		if ok.is_empty():
			lost.append(_name(str(a["tid"])))
		else:
			keep.append({"tid": a["tid"], "guns": ok, "sec": str(a.get("sec", ""))})
	aims = keep
	if not _aimed(target):
		target = "" if aims.is_empty() else str(aims[-1]["tid"])
	if _pinned_uid != "" and not _aimed(_pinned_uid) and _pinned_uid != target and VU.get(_pinned_uid, {}).get("side", "") == "enemy":
		_pinned_uid = target
		_sync_pinned_inspect()
		if _pinned_uid == "":
			_hud_unpin_target()
	_sync_input_state()
	if not lost.is_empty():
		hud.toast("No gun bears on %s from here: that pick is dropped." % ", ".join(lost))


func _update_target_plan(tid: String, allow_stationary: bool) -> void:
	atk = null
	var guns := _firing_set(tid)
	if not guns.is_empty():
		target = tid if allow_stationary else ""
		if allow_stationary:
			aims.append({"tid": tid, "guns": guns})
			armed = -1
		return
	# Out of reach from here: show the stop and path only if the current guns can fire on the way.
	atk = _attack_move(tid) if int(_sel_unit().get("moveLeft", 0)) > 0 else null
	target = tid if atk != null else ""


# F1: drop the plan or the target; nothing was sent to the rules, so nothing changes
func _cancel(why: String) -> void:
	_clear_rev_buffer()
	if plan != null or target != "" or not aims.is_empty():
		plog.note("cancels")
	if why != "click":
		_clear_queued_inputs("cancel")   # a click that cancels has its own place in the line, so what was given after it still counts
	if mode == "ram":
		mode = ""
	if not _ghost_threat.get("blast", {}).is_empty():
		# A stationary pointer must not immediately recreate the canceled warning as a hover.
		hover = Vector2i(99999, 99999)
		board.set_hover(hover.x, hover.y)
	cmd_armed_t = -9.0
	_plan_clear()
	wing_sel = ""
	_sync_input_state()
	if sfx != null:
		sfx.play("ui_cancel")
	_refresh_ui()


# F1: commit what is planned, once: the move, the attack-move, or the fire on the target
func _confirm(card_id = null) -> void:
	# A card press belongs to that pin, even if a threat calculation delayed the input.
	if (wing_sel != "" or mode not in ["", "ram"]) and not _inputs_waiting():
		return
	if _queue_threat_input(_confirm.bind(card_id)):
		return
	if card_id != null and (card_id != _pinned_uid or not _fire_ready(card_id)):
		_refresh_ui()
		return
	if not _can_act() or not _usable(_sel_unit()) or not _api_join():
		return
	if mode == "ram":
		_ram_commit()   # issue 1444: the armed ram's second step
		return
	var id := sel
	var tid := target
	if atk != null and tid != "":
		var wsel = atk["weapons"]
		plog.act("attack_move", {"cost": int(atk["st"].cost), "guns": int(atk["n"]), "target": str(VU.get(tid, {}).get("cls", "")), "tid": tid})
		cmd_armed_t = -9.0   # issue 4338: mouse-only confirm clears any armed or lapsed Command, matching keyboard confirm
		_plan_clear()
		armed = -1
		sfx.play("ui_confirm")
		_cmd(func(): return api.attack_move(id, tid, wsel))
		return
	# Issue 1589 (Ryan, Nov 22 2026): the commit. The planned move and every planned volley go to the rules in one command,
	# so they come back as one batch and play as one event (issue 1581's hand-off turns the guns onto the first target while
	# the hull brakes). A pick the move made impossible (damage on the way, the ship lost) is dropped and the toast says so.
	var st = plan
	var rot := 0
	if st != null and st.has("rot"):
		rot = int(st["rot"])   # a turn in place: the rules' rotate, once per step, as Q/E always did
		st = null
	elif st != null and not _plan_moves(_sel_unit()):
		st = null   # the ghost is where the ship already sits: nothing to move
	var picks: Array = aims.duplicate(true)
	if st == null and rot == 0 and picks.is_empty():
		return
	cmd_armed_t = -9.0   # issue 4338: mouse-only confirm clears any armed or lapsed Command, matching keyboard confirm
	_plan_clear()
	armed = -1
	if st != null:
		plog.act("move", {"cost": int(st.cost), "to": "%d,%d" % [int(st.q), int(st.r)], "f": int(st.f)})
	if rot != 0:
		plog.act("rotate", {"d": rot})
	for pk in picks:
		plog.act("fire", {"guns": (pk["guns"] as Array).size(), "target": str(VU.get(str(pk["tid"]), {}).get("cls", "")), "tid": str(pk["tid"]), "planned": st != null, "sec": str(pk.get("sec", ""))})
	sfx.play("ui_confirm", {"gain": 0.707946} if picks.is_empty() else {})
	var dropped: Array = []   # an Array, not a packed one: the lambda below must add to this same list
	var moved_ok := [true]
	_cmd(func():
		var any := false
		if st != null:
			if not api.move(id, st):
				moved_ok[0] = false
				return false
			any = true
		for k in absi(rot):
			if not api.rotate(id, signi(rot)):
				moved_ok[0] = any
				break
			any = true
		for pk in picks:
			var t_id := str(pk["tid"])
			var sec = str(pk.get("sec", "")) if str(pk.get("sec", "")) != "" else null   # issue 2033: the called section, or none
			var shot := false
			var lost := false
			for i in pk["guns"]:
				var me = api.unit(id)
				var tu = api.unit(t_id)
				if me == null or _jt(me.get("dead")) or api.phase != "player":
					lost = true
					break
				if tu == null or _jt(tu.get("dead")):
					break
				if api.can_fire(id, int(i), t_id) and api.fire(id, int(i), t_id, sec):
					shot = true
					any = true
				else:
					lost = true
			if lost or not shot:
				dropped.append(_name(t_id))
		return any)
	if not moved_ok[0]:
		hud.toast("That move or turn can no longer be made from here. Plan it again.")
	elif not dropped.is_empty():
		hud.toast("Not every planned shot could fire after the move (%s). The card shows what is left." % ", ".join(PackedStringArray(dropped)))


# F1: after the picture has caught up with the rules in the player's phase: keep the acting ship up, end a ship that has
# nothing left to do, or hand over the next ready ship (the camera glides to it when it is not already in view)
func _after_batches() -> void:
	if bot or showcase or ended or api == null or warming or api.phase != "player":
		return
	var active := _active_id()
	# the play log: an entry whose ship stopped without our End (the rules ended it, or it died)
	if plog.is_open() and plog.open_for() != active:
		var lu: Dictionary = VU.get(plog.open_for(), {})
		if lu.is_empty() or lu.get("dead", false):
			plog.close("died")
		elif lu.get("activated", false):
			_tip_retire_seen("fired", "activation_complete")
			plog.close("rules")
	if target != "" and (not VU.has(target) or VU[target]["dead"]):
		if _pinned_uid == target: _pinned_uid = ""
		target = ""; atk = null; _sync_pinned_inspect()
	if active != "":
		if sel != active:
			sel = active
			up_idx = _fleet_index(active)   # issue 4590: Tab or a pick while its first move played must not make the hand-over skip a ship
			_update_reach()
		if _nothing_left(active):
			_auto_end(active)
		return
	if sel != "" and _usable(_sel_unit()):
		# issue 3141: a ship picked in the fleet list during the enemy's step stays up without a hand-over; give it its entry
		# A ship already spent at the pick can be ready in the new round. Continue after it, not the old round's last ship.
		up_idx = _fleet_index(sel)
		if plog.open_for() != sel:
			plog.open(_sel_unit(), int(V.get("round", 0)), "roster")
		# Issue 4554: picked while the last order still played, its turn starts here. A card whose own ship can still act this
		# round stays: that ship was only left for a look round the fleet.
		tip_slot = "%s:player:%s" % [str(V.get("round", 1)), sel]
		if tip_card_slot.get_slice(":", 0) != str(V.get("round", 1)) or not _usable(VU.get(tip_card_slot.get_slice(":", 2), {})):
			_tip_turn_passed()
		return
	# A Command can finish with a spent card open. Include the ready ship only if the
	# cursor agrees. A mid-move look can leave the log on another ship after the mover dies.
	var up := _up_ship()
	if up != "" and _fleet_index(up) == up_idx:
		up_idx = _fleet_index(up) - 1
	_hand_over()


func _hand_over() -> void:
	var ready := _ready_ships()
	if ready.is_empty():
		return
	var pick: String = ready[0]
	for id in ready:
		if _fleet_index(id) > up_idx:
			pick = id
			break
	tip_handed = true
	select(pick, "auto")
	up_idx = _fleet_index(pick)
	_mark_handover()
	if chime_round != int(V.get("round", 0)):
		chime_round = int(V.get("round", 0))
		sfx.turn("player")


# Issue 2463: a person's ship ends from the shared verdict, with its toast; a bot's from the rules' own test. Follows the
# current controller: the capture modes hand the battle to the bot mid-game (Astra round 3).
func _sync_handoff() -> void:
	if api != null and "human_handoff" in api:
		api.human_handoff = not bot and not showcase


# true when the acting ship cannot do anything more this round. Issue 2463 (R490): the answer is the rules' one,
# ui_info "can_act" is shared with the End ship step and the AI. Turning in place counts only when it opens a move,
# a shot, a useful ability, a ram or an order.
func _nothing_left(id: String) -> bool:
	var u: Dictionary = VU.get(id, {})
	if u.is_empty() or u["dead"] or not u["active"]:
		return false
	var ui := _ui(id)
	if ui.is_empty() or not ui.has("can_act"):
		return false
	return not bool(ui["can_act"])


func _auto_end(id: String) -> void:
	if ending:
		return
	ending = true
	hud.toast("The %s has nothing left to do this round: next ship." % _name(id))
	_refresh_ui()
	var g := _gen
	var order_round := int(V.get("round", 0))
	await get_tree().create_timer(0.8, false).timeout
	if not _stale(g):
		_auto_end_finish(id, order_round)


func _auto_end_finish(id: String, order_round: int) -> void:
	if int(V.get("round", 0)) != order_round:
		ending = false
		_refresh_ui()
		return
	var finish := _auto_end_finish.bind(id, order_round)
	if _queue_threat_input(finish, false):
		return
	if _orders_paused() or _battle_modal_open():
		_threat_inputs.append(finish)
		return
	ending = false
	if is_inside_tree() and not ended and _can_act() and _active_id() == id and _nothing_left(id):
		_end_ship("nothing_left")
	else:
		_refresh_ui()


# F1 (Opus, Nov 1, vetoable): in a swarm phase your strike craft fly together. From a run of your squadrons'
# activations, every wing's first move starts at once; their shots then play in the rules' order. Presentation only:
# the events and their order in the rules are unchanged, the picture just overlaps the burns.
func _is_wing(id) -> bool:
	var u: Dictionary = VU.get(id, {})
	if u.is_empty() and views.has(id):
		u = views[id].u
	return bool(u.get("squadron", false))


func _wings_together(evs: Array, i: int, pre: Dictionary) -> void:
	var gen := _gen
	var picks: Array = []
	var seen := {}
	var j := i
	while j < evs.size():
		var x: Dictionary = evs[j]
		if x["t"] in ["round", "side", "end"]:
			break
		if x["t"] == "activation" and not (str(x.get("side", "")) == "player" and _is_wing(x["unit"])):
			break
		if x["t"] == "move" and not pre.has(j) and _is_wing(x["unit"]) and _side(x["unit"]) == "player" and not seen.has(str(x["unit"])):
			seen[str(x["unit"])] = true
			picks.append(j)
		j += 1
	if picks.size() < 2:
		return
	var ids: Array = []
	for k in picks:
		pre[k] = true
		ids.append(evs[k]["unit"])
		_play_move(evs[k]["unit"], evs[k]["path"], false)   # not awaited: the burns overlap
	wings_together.emit(ids.size())
	var elapsed_ms := 0
	var prev_ms := Time.get_ticks_msec()
	while not _stale(gen) and not quitting and is_inside_tree() and elapsed_ms < 12000:
		var wait_tree := get_tree()
		if wait_tree == null:
			return
		await wait_tree.process_frame
		if _stale(gen) or quitting or not is_inside_tree():
			return
		var tree := get_tree()
		if tree == null:
			return
		var now_ms := Time.get_ticks_msec()
		if not tree.paused:
			elapsed_ms += maxi(0, now_ms - prev_ms)
		prev_ms = now_ms
		var any := false
		for id in ids:
			var sv = views.get(id)
			if sv != null and not sv.dead and sv.busy():
				any = true
		if not any:
			break


# F1: the enemy's turn strip: whose ship is acting and how far through their ships this round the enemy is
func _enemy_phase(uid: String) -> void:
	_clear_fire_feedback()
	if hud._phase_kind != "enemy":
		hud.set_panel(_panel_info(true))
	var total := 0
	var done := 0
	for u in V.get("units", []):
		if u["side"] == "enemy" and not u["squadron"] and not u["dead"]:
			total += 1
			if u["activated"]:
				done += 1
	var F = TBL.get("FACTIONS", {}).get(_enemy_fac(), {})
	var fname := str(F.get("n", "Enemy")) if F is Dictionary else "Enemy"
	var who := ""
	if uid != "" and VU.has(uid):
		if VU[uid]["squadron"]:
			who = "  ·  their wings attack"
		else:
			done = mini(done + 1, maxi(total, 1))
			who = "  ·  [color=#e2d2ff]%s[/color]  ·  ship %d of %d" % [_name(uid), done, total]
	hud.set_phase("enemy", "[b][color=#c4a4ff]ENEMY TURN[/color][/b]  ·  %s%s  ·  [color=#8d86a0]%s hurries[/color]" % [fname, who, KeyBindings.confirm_keys()],
		float(done) / maxf(1.0, float(total)), _enemy_actor_info(uid))


func _enemy_actor_info(id: String) -> Dictionary:
	var u: Dictionary = VU.get(id, {})
	if u.is_empty() and is_instance_valid(views.get(id)):
		u = views[id].u
	if u.get("side", "") != "enemy":
		return {}
	var weapons := PackedStringArray()
	for w in u.get("weapons", []):
		var label := str(w.get("name", ""))
		if label != "" and label not in weapons:
			weapons.append(label)
	var name := str(u.get("name", ""))
	return {"id": id, "name": name if name != "" else "Strike craft", "cls": _class_label(u.get("cls", "")), "weapons": weapons}


# F1: reinforcements arrive through a rift, with a banner, names and a camera nudge.
func _arrive(list: Array) -> void:
	var gen := _gen
	for u in list:
		_make_view(u)
		arrived[str(u["id"])] = int(V.get("round", 0))
	if bot:
		return
	arrival.emit(list)
	var mine: Array = list.filter(func(x): return x["side"] == "player")
	var c := Vector3.ZERO
	var arrival_index := 0
	for u in list:
		var p: Vector3 = board.hex_world(int(u["q"]), int(u["r"]))
		sfx.play("arrive_jump", {"pos": p, "rate": 0.92 if u["side"] == "enemy" else 1.0, "delay": arrival_index * 0.14})
		arrival_index += 1
		c += p
		if gfx == null or gfx.rift_in(str(u["id"]), 1.0, minf((arrival_index - 1) * 0.14, 0.56)) < 0.0:
			_flash(p + Vector3(0, 2, 0), 24.0, Color(0.6, 0.9, 1.0) if u["side"] == "player" else Color(1.0, 0.5, 0.4), 0.6)
		_float(u["id"], "Arrived", Color("#52f0c4") if u["side"] == "player" else Color("#ff8a72"), -30)
	c /= float(list.size())
	var names := " and ".join(PackedStringArray(list.map(func(x): return Words.ship_with_article(str(x["name"])))))
	if not mine.is_empty():
		hud.banner("Reinforcements", Color("#52f0c4"), 1.4)
		hud.toast("Reinforcements: %s %s your fleet." % [names, "joins" if list.size() == 1 else "join"])
	else:
		hud.banner("Enemy reinforcements", Color("#ff8a6a"), 1.4)
		hud.toast("Enemy reinforcements: %s %s arrived." % [names, "has" if list.size() == 1 else "have"])
	var mark_allies := not follow and not mine.is_empty()
	if mark_allies:
		var cells := {}
		for ally in mine:
			cells[board.key(ally["q"], ally["r"])] = true
		board.set_arrival(cells, "player")
	var arrival_cam := not mark_allies and cam_director.request_arrival(game_t)
	var keep := {"t": Vector3(cam.t.x, 0.0, cam.t.z)}
	if arrival_cam:
		cam.glide(c, 1.0)
	await get_tree().create_timer(1.6, false).timeout
	if _stale(gen):
		if arrival_cam:
			cam_director.release_arrival()
		return
	if mark_allies:
		board.set_arrival(_arrival_keys, _arrival_side)
	if arrival_cam:
		if cam_director.active_priority == CamDirector.Priority.ARRIVAL and not cam_director.manual_active(game_t):
			cam.glide(keep["t"], 0.9)
		cam_director.release_arrival()


func _clear_fire_feedback() -> void:
	hud.show_tip("", Vector2.ZERO)
	if hud.toast_lbl.text == NO_READY_GUN_IN_RANGE:
		hud.toast("")


# Issue 4837: the rules say whether Brace stops this ship's guns (battle_api.gd view). A Juggernaut that rammed is braced and still fires.
static func _brace_blocks_fire(u: Dictionary) -> bool:
	return bool(u.get("brace_blocks_fire", u.get("braced", false)))


func _cant_fire_reason(t_id: String) -> String:
	var u: Dictionary = VU.get(sel, {})
	if u.is_empty():
		return ""
	if _brace_blocks_fire(u):
		return "This ship is braced and can't fire."
	var shot = _shot_state(t_id)
	var ru = api.unit(sel) if api != null and _api_join() else null
	var tu = api.unit(t_id) if ru != null else null
	var gsrc = _R().stateView(ru, shot) if shot != null and ru != null else null
	var any_ready := false
	var in_range := false
	var in_arc := false
	for w in u["weapons"]:
		if w["kind"] == "flak" or not w["ready"] or (armed >= 0 and int(w["i"]) != armed):
			continue
		any_ready = true
		if gsrc != null and tu != null:
			var rw = ru["weapons"][int(w["i"])]
			var d: float = _R().hdist(gsrc, tu)
			if d >= 1 and d <= float(rw["r"]):
				in_range = true
				if _R().inArc(gsrc, tu, rw["arc"]) or _R().chaserArc(gsrc, rw, tu):
					in_arc = true
		else:
			var t := _wtarget(sel, int(w["i"]), t_id)
			if t.get("inRange", false):
				in_range = true
				if t.get("inArc", false):
					in_arc = true
	if not any_ready:
		return "Every gun has already fired or is reloading."
	if not in_range:
		return NO_READY_GUN_IN_RANGE
	if not in_arc:
		return "No ready gun points at it. Turn the ship (%s/%s) or move." % [KeyBindings.key_label(&"vs_turn_left"), KeyBindings.key_label(&"vs_turn_right")]
	return _blocker_text(VU.get(t_id, {}))


# Issue 3111 run 2 (Artoo on PR 3161): hit/damage preview, board blocker outlines and tooltip blocker text all share
# the same firing pose (_shot_state), keeping planned position, facing and both occupied hexes of a two-hex ship.
func _shot_source(t_id: String) -> Dictionary:
	var u := _sel_unit()
	if u.is_empty(): return {}
	var shot = _shot_state(t_id)
	if shot == null:
		return u
	if api != null and _api_join():
		var ru = api.unit(sel)
		if ru != null:
			return _R().stateView(ru, shot)
	var pose := u.duplicate()
	pose["q"] = shot.q
	pose["r"] = shot.r
	pose["facing"] = shot.f
	return pose


func _shot_blockers(t: Dictionary) -> Array:
	if t.is_empty(): return []
	var src := _shot_source(str(t.get("id", "")))
	if src.is_empty(): return []
	return api.line_blockers(src, t)


func _blocker_text(t: Dictionary, blockers = null) -> String:
	# Council 29 (issue 1401): the board shows no hex numbers, so name the outlined blockers by kind and count, not "at 9,10"
	# issue 2464 (RC10): counted after aliases resolve (a rock hex and an asteroid hole are both asteroids), named through
	# the one terrain words lookup in the singular or plural
	var lb: Array = _shot_blockers(t) if blockers == null else blockers
	var kinds: Array = []
	for h in lb:
		# issue 3111 run 2: the station map's big station is one station however many of its hexes the line crosses
		if str(h.kind) == "station" and "station" in kinds and str(_R().terr(int(h.q), int(h.r))) == "station": continue
		kinds.append(str(h.kind))
	var names := TERRAIN_WORDS.marked(TBL, kinds, {"deadstar": _R().dead_star_name(_R().RUN, true)})
	if names.is_empty(): return "Line of sight is blocked."
	# issue 3111 run 2: a station or rock field blocks its whole outlined area, not only the piece drawn there
	var area := " Its whole outlined area blocks shots, not only the part you can see." if not api.blocker_area(lb).is_empty() else ""
	return "Blocked by %s.%s" % [" and ".join(names), area]


func _tip() -> String:
	if hover.x == 99999 or busy or not _api_join() or api.phase != "player":
		return ""
	var u := _unit_at(hover.x, hover.y)
	var s := _sel_unit()
	# issue 1444: an armed ram, or a nova aim shows its own forecast first
	if mode == "nova" and _usable(s):
		return _nova_tip(hover.x, hover.y)
	if mode == "blink" and _usable(s):
		for h in _ability_hexes():
			if Vector2i(h.q, h.r) == hover:
				return "Click to jump here. Esc cancels."
		return "Pick an open jump hex. Esc cancels."
	var rm0 = _ui(sel).get("ram") if mode == "ram" else null
	if rm0 is Dictionary and _usable(s) and not u.is_empty() and str(u["id"]) == str(rm0["target"]):
		return _ram_forecast(sel)
	# Artoo on 3efe48c3: a ship on or beside the relay still shows the relay rule and score under its own tip
	var on_relay := _relay_line(hover.x, hover.y)
	var relay_tail := ("\n" + on_relay) if on_relay != "" else ""
	if not u.is_empty() and u["side"] == "enemy" and _usable(s):
		return _attack_tip(u["id"]) + relay_tail
	if not u.is_empty():
		return _ship_tip(u) + ("\n" + api.entry_reason(sel, hover.x, hover.y) if not s.is_empty() and u.id != s.id else "") + relay_tail
	var hk: String = board.key(hover.x, hover.y)
	if reach_map.has(hk):
		var st = plan if (plan != null and hk == plan_k) else _hover_state(hk)
		if _tip_out is Dictionary: _fill_hover_card(_tip_out as Dictionary, hk, s, st)
		var t := "[b][color=#7fc4ff]%s[/color][/b]\n%d movement%s." % ["Planned move" if hk == plan_k else "Move here", int(st.cost), (", %d turn%s" % [int(st.get("t", 0)), "" if int(st.get("t", 0)) == 1 else "s"]) if int(st.get("t", 0)) > 0 else ""]
		# Issue 3999 (R177): "guns bear" says enough; the enemies that can reach the spot (Council 7, issue 1401) moved out
		# of this tip to the exposure tag and threat arcs drawn on the spot itself (_ghost_threat, _wave_marks).
		if int(st.get("gunsOf", 0)) > 0:
			t += "\n%d of %d guns bear." % [int(st.get("guns", 0)), int(st.get("gunsOf", 0))]
		var wl := _well_line(hover.x, hover.y)
		if wl != "":
			t += "\n" + wl
		var rl := _relay_line(hover.x, hover.y)
		if rl != "":
			t += "\n" + rl
		var entry := _entry_tip(hk)
		if entry != "":
			t += "\n" + entry
		# Issue 3999 (R177): the keys as verbs, the click's real effect first (a first click plans, the second commits).
		var turn_pair := "%s/%s" % [KeyBindings.key_label(&"vs_turn_left"), KeyBindings.key_label(&"vs_turn_right")]
		t += "\n[color=#7c8674]%s[/color]" % ("%s: Confirm · %s: Face · Esc: Clear" % [KeyBindings.confirm_keys(), turn_pair] if hk == plan_k else "Click: Move · %s: Face" % turn_pair)
		return t
	if _tip_out is Dictionary: _fill_hover_card(_tip_out as Dictionary, hk, s)
	var rest := _hex_tip(hk, s)
	var relay := _relay_line(hover.x, hover.y)
	if relay != "":
		return relay + ("\n" + rest if rest != "" else "")
	return rest


func _can_cross_loose(q: int, r: int, s: Dictionary) -> bool:
	if sel == "" or wing_sel != "" or s.is_empty() or not _can_act() or not _usable(s) or bool(s.get("fired", false)) or bool(s.get("braced", false)) or reach_map.is_empty() or reach_states.is_empty() or _reach_sel != sel or _reach_ver != int(api.version): return false
	return reach_states.any(func(st: Variant) -> bool: return st is Dictionary and not (int((st as Dictionary).get("q", 99999)) == q and int((st as Dictionary).get("r", 99999)) == r) and (st as Dictionary).get("path") is Array and ((st as Dictionary)["path"] as Array).any(func(p: Variant) -> bool: return p is Dictionary and int((p as Dictionary).get("q", 99999)) == q and int((p as Dictionary).get("r", 99999)) == r and int((p as Dictionary).get("over", 0)) == 1))
func _fill_hover_card(out: Dictionary, hk: String, s: Dictionary, st: Variant = null) -> void:
	var notes: Array[String] = []; var w: Variant = api.world_info().get("well") if st != null and api != null else null; var rh: Variant = _relay_hex()
	if w is Dictionary:
		var rr: Variant = _R(); var d := _hex_d(hover.x, hover.y, int((w as Dictionary)["q"]), int((w as Dictionary)["r"])); var sn: String = rr.dead_star_name(rr.RUN)
		notes.append("%s rim: %d hull damage at round start (+1 move)." % [sn, int(rr.WELL_DMG)] if d <= int(rr.WELL_RIM) else ("%s pull: dragged 1 hex inward at round start (+1 move)." % sn if d <= int(rr.WELL_PULL) else ("%s slingshot: +1 move at round start." % sn if d <= int(rr.WELL_ASSIST) else "")))
	if rh is Vector2i and _hex_d(hover.x, hover.y, (rh as Vector2i).x, (rh as Vector2i).y) <= 1: notes.append("%s (you %d/3, them %d/3)\n%s" % ["Relay" if hover == (rh as Vector2i) else "Next to the relay", int(V["obj"].get("score", 0)), int(V["obj"].get("escore", 0)), RELAY_RULE])
	for edge: Array in _entry_edges().filter(func(e: Array) -> bool: return (e[0] as Dictionary).has(hk)): notes.append("%s: %s" % [str(edge[1]), str(edge[3])])
	if st is Dictionary:
		if board.zone_of.has(hk): notes.append(str({"exit": "Exit: end move here to jump clear.", "texit": "Transport exit.", "guard": "Station perimeter."}.get(board.zone_of[hk], "")))
		var sd: Dictionary = st as Dictionary; var planned: bool = plan != null and hk == plan_k; var tgt: bool = _in_targeting_mode(); var has_g: bool = sd.has("guns") and sd.has("gunsOf") and int(sd.get("gunsOf", 0)) > 0; var alts: Variant = reach_alt.get(hk, []); var prompts: Array = [["Esc", "Cancel"]] if tgt else ([[KeyBindings.confirm_keys(), "Confirm"]] if planned else ([["Click", "Plan"]] if not s.is_empty() and _usable(s) else []))
		if not tgt and alts is Array and (alts as Array).size() > 1 and (planned or (plan == null and not _aim_holds_hover() and hk != _own_hex())): prompts.append(["%s/%s" % [KeyBindings.key_label(&"vs_turn_left"), KeyBindings.key_label(&"vs_turn_right")], "Face"])
		if not tgt and planned: prompts.append(["Esc", "Clear"])
		out.merge({"kind": "move", "planned": planned, "cost": int(sd.get("cost", 0)), "turns": int(sd.get("t", 0)), "guns": int(sd.get("guns", 0)) if has_g else 0, "guns_of": int(sd.get("gunsOf", 0)) if has_g else 0, "prompts": prompts, "notes": notes}, true); return
	if st != null or board.zone_of.has(hk): return
	var mv: Variant = V.get("map"); var hole_k := ""; var tv: Variant = V.get("terrain", {}); var terr: String = str((tv as Dictionary).get(hk, "")) if tv is Dictionary else ""; var ti: Dictionary = TBL.get("TERRAIN_INFO", {})
	for h: Variant in ((mv as Dictionary).get("holes", []) if mv is Dictionary else []):
		if h is Dictionary and (h as Dictionary).get("cells") is Array and ((h as Dictionary)["cells"] as Array).any(func(c: Variant) -> bool: return c is Array and (c as Array).size() >= 2 and int((c as Array)[0]) == hover.x and int((c as Array)[1]) == hover.y): hole_k = str((h as Dictionary).get("kind", "asteroid")); break
	if hole_k == "" and not (terr in ["neb", "debris", "storm", "rock", "hulk", "station", "planet"]): return
	var solid: bool = hole_k != "" or terr in ["station", "planet"]; var kind: String = hole_k if hole_k != "" else terr; var info: Variant = ti.get(TERRAIN_WORDS.canon(TBL, kind), {}); var inf: Dictionary = info as Dictionary if info is Dictionary else {}; var loose: bool = not solid and kind in ["rock", "hulk"]; var can_x: bool = loose and _can_cross_loose(hover.x, hover.y, s)
	var title: String = (_R().dead_star_name(_R().RUN) if kind == "deadstar" else str(HOLE_NAME.get(kind, inf.get("n", kind.capitalize())))) if hole_k != "" else str(inf.get("n", kind.capitalize())); var mb: Variant = TBL.get("MOVE_BASE", {}); var mr: Variant = TBL.get("MOVE_RULES", {}); var def_o: int = int((mb as Dictionary).get("over", 1)) if mb is Dictionary else 1; var fr: Variant = (mr as Dictionary).get(FactionIds.canon(s.get("fac", "")), {}) if mr is Dictionary else {}
	if not solid and not can_x and ((loose and wing_sel != "") or not s.is_empty()):
		var ml: float = float(s["moveLeft"]) if s.get("moveLeft") != null else float(s.get("mp", 0.0))
		notes.append("Wings cannot cross this hex." if loose and (wing_sel != "" or bool(s.get("squadron", false))) else ("This ship has already acted this round." if bool(s.get("activated", false)) else ("This ship is braced." if bool(s.get("braced", false)) else ("No movement left for this ship." if ml <= 0.0 else ("Cannot cross terrain after firing." if loose and bool(s.get("fired", false)) else api.entry_reason(sel, hover.x, hover.y))))))
	out.merge({"kind": "ground", "title": title, "terrain_kind": kind, "solid": solid, "can_cross": can_x, "over_cost": (int((fr as Dictionary).get("over", def_o)) if fr is Dictionary else def_o) if can_x else 0, "swatch": Color(Board.SOLID_EDGE_C, 1.0).to_html(false) if (solid or loose) else _key_swatch(kind, inf), "notes": notes}, true)
# a hex off the move range: who enters there, then its objective zone, its terrain, or why the selected ship cannot enter it
func _hex_tip(hk: String, s: Dictionary) -> String:
	return "\n".join([_entry_tip(hk), _ground_tip(hk, s)]).strip_edges()


func _ground_tip(hk: String, s: Dictionary) -> String:
	if board.zone_of.has(hk):
		var zi := {"exit": ["Exit", "A ship that ends its move here jumps clear of the battle."], "texit": ["Transport exit", "An enemy transport that reaches this edge gets through."],
			"guard": ["Station perimeter", "Every enemy ship this close to the station at the start of a round knocks out 1 integrity."]}.get(board.zone_of[hk], ["", ""])
		return "[b]%s[/b]\n%s" % [zi[0], zi[1]]
	var terr := str(V.get("terrain", {}).get(hk, ""))
	if terr != "":
		var info = TBL.get("TERRAIN_INFO", {}).get(terr, {})
		if info is Dictionary and not info.is_empty():
			# issue 2464 (RC10): one terrain words table (rules TERRAIN_INFO): what it looks like, then what it does
			var words := (str(info.get("look", "")) + " " + str(info.get("fx", info.get("d", "")))).strip_edges()
			var text := "[b]%s[/b]\n%s" % [str(info.get("n", terr)), words]
			if TBL.get("BLOCKING", {}).get(terr, false) or not s.is_empty():
				text += "\n" + api.entry_reason(sel, hover.x, hover.y)
			return text
		return "[b]%s[/b]" % terr.capitalize()
	return api.entry_reason(sel, hover.x, hover.y) if not s.is_empty() else ""


# the terrain legend (ui3d.js refreshLegend): the encounter, the zones and the terrain kinds on this board; blockers share
# one row ("Asteroids, Station: Blocks movement and line of fire.", the blockers' shared fx words from TERRAIN_INFO)
# Issue 4273 (Playtest 7 #011, #021): the big solid pieces (map.holes) are no terrain, so the key never named them and a
# moonlet or a dead capital looked as crossable as the loose Asteroids and Wreck hexes. Each kind gets a row and a name.
const HOLE_NAME := {"moon": "Moonlet (solid)", "comet": "Comet nucleus", "asteroid": "Solid asteroid mass", "hulk": "Derelict capital"}


# the solid pieces on this board: [name, swatch, what it does], one row for each kind, in the board's order
func _hole_rows(present: Dictionary) -> Array:
	var TI: Dictionary = TBL.get("TERRAIN_INFO", {})
	var m = V.get("map")
	var rows: Array = []
	var named := {}
	for hole in (m.get("holes", []) if m is Dictionary else []):
		var kind := str(hole.get("kind", "asteroid"))
		if (hole.get("cells", []) as Array).is_empty() or (present.has(kind) and not HOLE_NAME.has(kind)):
			continue   # a station that is also terrain already has its row; a dead capital beside loose Wreck hexes needs both
		var info: Dictionary = TI.get(TERRAIN_WORDS.canon(TBL, kind), {})
		var word: String = _R().dead_star_name(_R().RUN) if kind == "deadstar" else str(HOLE_NAME.get(kind, info.get("n", kind.capitalize())))
		# the table's hole words (issue 4267) when it has them, else what the solid station does
		var fx := str(info.get("hole_fx", TI.get("station", {}).get("fx", "")))
		if not named.has(word):
			named[word] = true
			var row: Array = [word, Color(Board.SOLID_EDGE_C, 1.0).to_html(false), fx]   # the solid outline's colour
			if kind in ["moon", "comet", "asteroid", "hulk", "station", "planet", "deadstar"]: row.append({"kinds": [kind], "solid": true})
			rows.append(row)
	return rows


# Issue 4302 (B10): a swatch is the colour the board shows. The storm is its own blue lightning (the key said yellow), solid
# ground its amber rim and debris its sand rim, so debris and asteroids no longer share one tan.
func _key_swatch(kind: String, info: Dictionary) -> String:
	if kind == "storm":
		return Color(Board.LS.ROLE["bolt_corona"], 1.0).to_html(false)
	return Color(Board.EDGE_C[kind], 1.0).to_html(false) if Board.ZONE_TINT.has(kind) else str(info.get("col", "#888888"))


func _player_cross_mode() -> String:
	var mb: Variant = TBL.get("MOVE_BASE", {}); var mr: Variant = TBL.get("MOVE_RULES", {}); var us: Variant = V.get("units", [])
	var def_o: float = float((mb as Dictionary).get("over", 1.0)) if mb is Dictionary else 1.0
	var fold: bool = false; var ord: bool = false
	for u: Variant in (us as Array if us is Array else []):
		if not (u is Dictionary) or str(u.get("side", "")) != "player" or bool(u.get("dead", false)) or bool(u.get("fled", false)) or bool(u.get("squadron", false)): continue
		var fr: Variant = (mr as Dictionary).get(str(u.get("fac", "")), {}) if mr is Dictionary else {}
		if (float((fr as Dictionary).get("over", def_o)) if fr is Dictionary else def_o) <= 0.0: fold = true
		else: ord = true
	return "mixed" if (fold and ord) else ("all_fold" if fold else ("all_ordinary" if ord else "none"))
func _legend_state_sig() -> String:
	var seen: Dictionary = {}; var tv: Variant = V.get("terrain", {})
	for k: Variant in ((tv as Dictionary).values() if tv is Dictionary else []): seen[str(k)] = true
	var ks: Array = seen.keys(); ks.sort()
	return "%s|%s" % [",".join(PackedStringArray(ks)), _player_cross_mode()]


func _legend() -> void:
	var TI: Dictionary = TBL.get("TERRAIN_INFO", {})
	var BL: Dictionary = TBL.get("BLOCKING", {})
	var present := {}
	for k in V["terrain"].values():
		present[str(k)] = true
	var rows: Array = []
	for z in ["exit", "texit", "guard"]:
		if z in board.zone_of.values():
			var zi: Array = {"exit": ["Exit", "#7dff9b", "A ship that ends its move here jumps clear of the battle."],
				"texit": ["Transport exit", "#e07a70", "An enemy transport that reaches this edge gets through."],
				"guard": ["Station perimeter", "#e07a70", "Every enemy ship this close to the station at the start of a round knocks out 1 integrity."]}[z]
			rows.append(zi)
	if _relay_hex() != null:
		rows.append(["Relay (gold hex)", RELAY_COL, RELAY_RULE])   # Council item 23 (issue 1403)
	for edge: Array in _entry_edges():
		rows.append([edge[1], Color(edge[2], 1.0).to_html(false), edge[3]])
	var blockers := {}
	for k in TI.keys():
		if not present.has(k):
			continue
		var info: Dictionary = TI[k]
		if BL.has(k):
			var fx := str(info.get("fx", "")); var solid: bool = not (str(k) in ["rock", "hulk"]); var bk: String = "%s|%d" % [fx, int(solid)]
			if not blockers.has(bk): blockers[bk] = {"names": [], "kinds": [], "solid": solid, "fx": fx, "col": Color(Board.SOLID_EDGE_C, 1.0).to_html(false)}
			(blockers[bk]["names"] as Array).append(str(info.get("n", k))); (blockers[bk]["kinds"] as Array).append(str(k))
			continue
		var row: Array = [str(info.get("n", k)), _key_swatch(str(k), info), str(info.get("fx", ""))]
		if str(k) in ["neb", "debris", "storm"]: row.append({"kinds": [str(k)], "solid": false})
		rows.append(row)
	rows.append_array(_hole_rows(present))
	var cross_mode: String = _player_cross_mode()
	for bk: Variant in blockers:
		var g: Dictionary = blockers[bk]; var meta: Dictionary = {"kinds": g["kinds"], "solid": bool(g["solid"])}
		if not bool(g["solid"]): meta["cross_mode"] = cross_mode
		rows.append([", ".join(g["names"]), g["col"], g["fx"], meta])
	var o = V.get("obj")
	var o_type := str(o.get("type")) if o is Dictionary else "rout"
	var E = TBL.get("ENCOUNTERS", {}).get(o_type, null)
	var title := str(E.get("n", "")) if E is Dictionary else ""
	var desc := str(E.get("d", "")) if E is Dictionary else ""
	# issue 4042: Relay and Breakthrough also end when their fleet breaks (rules.gd checkEndRules), so the map key says so
	if o_type in ["hold", "break"] and not desc.to_lower().contains("break their fleet"):
		desc = (desc.strip_edges() + " Or break their fleet to win.").strip_edges()
	var shape = api.world_info().get("shape")
	if shape != null and str(shape) != "open" and TBL.get("SHAPES", {}).has(str(shape)):
		var board_name: String = _R().dead_star_name(_R().RUN) if shape == "deadstar" else str(TBL["SHAPES"][str(shape)]).to_lower()
		desc += " Board: %s." % board_name
	var mods: Array = _R().storyModifierLines()
	if not mods.is_empty(): desc += "\n" + " ".join(PackedStringArray(mods))
	_legend_sig = _legend_state_sig(); _legend_dirty = false
	hud.set_legend(title, desc.strip_edges(), rows)


func _ship_tip(u: Dictionary) -> String:
	var col := "#52f0c4" if u["side"] == "player" else "#c4a4ff"
	var d: Dictionary = disp.get(u["id"], {"hp": u["hp"], "sh": u["sh"]})
	var t := "[b][color=%s]%s%s[/color][/b]\n[color=#a7b09d]%s[/color]\nHull [color=#ffad3b]%s/%s[/color]" % [col, "\u2605 " if u["flagship"] else "", str(u["name"]), _class_label(u["cls"]), Words.hull_text(d["hp"]), Words.hull_text(u["maxHp"])]
	if float(u["shMax"]) > 0:
		t += "   Shield pool [color=#92b8e8]%d[/color]/%d" % [int(_z0(u.get("shp"))), int(u["shMax"])]
		# issue 3225 item 2: name the sides in words, and say nothing when none catch (was raw "sides 0 0 0 0")
		var sh: Array = d.get("sh", [])
		if sh.size() >= 4 and (sh as Array).any(func(v) -> bool: return int(v) > 0):
			t += "\nSides catch prow [color=#92b8e8]%d[/color], port [color=#92b8e8]%d[/color], starboard [color=#92b8e8]%d[/color], rear [color=#92b8e8]%d[/color]" % [int(sh[0]), int(sh[3]), int(sh[1]), int(sh[2])]
	if u["side"] == "player" and u["activated"]:
		t += "\n[color=#7c8674]Already acted this round.[/color]"
	return t


func _target_defenses(u: Dictionary) -> String:
	return HudModel.target_defenses(u, _R()).text


func _forecast_blocker(t_id: String, blockers: Array) -> String:
	if _brace_blocks_fire(VU[sel]):
		return "Braced. This ship cannot fire."
	if not blockers.is_empty():
		return _blocker_text(VU[t_id], blockers)
	if not aims.is_empty() and not _firing_set(t_id, false).is_empty():
		return "Guns in arc are aimed elsewhere."
	return _cant_fire_reason(t_id)


func _attack_tip(t_id: String) -> String:
	var ru = api.unit(sel)
	var tu = api.unit(t_id)
	var su: Dictionary = VU[sel]
	var tv: Dictionary = VU[t_id]
	var quad := 0
	var rear := false
	var rows := ""
	var hull := 0.0
	var sh := 0.0
	var n := 0
	var shot = _shot_state(t_id)
	var gsrc = ru if shot == null else _R().stateView(ru, shot)
	var burn := atk != null and target == t_id
	# The same weapon set and position as the activation card and target box.
	var firing := _shown_set(t_id)
	var volley := _volley_preview(sel, firing, t_id, shot, _aim_sec(t_id))
	var ready_unaimed: Array = _firing_set(t_id, true, [-1]) if _aimed(t_id) else []
	var idx: Array = range(su["weapons"].size()) if (burn or _aimed(t_id) or armed < 0) else [armed]
	var blockers := _shot_blockers(tv)
	for i in idx:
		var vw: Dictionary = su["weapons"][i]
		var w = ru["weapons"][i]
		var tg: Dictionary = volley[i] if i in firing else _wtarget(sel, i, t_id)
		if shot == null:
			quad = int(tg.get("quad", quad))
			rear = bool(tg.get("rear", rear))
		var right := ""
		if i in firing:
			hull += float(tg.get("hull", 0))
			sh += float(tg.get("shield", 0))
			n += 1
			right = HudModel.fold_note(tg) if tg.get("folded", false) else "[b][color=#ffb23e]%d%%[/color][/b] [color=#7c8674]%d\u00d7%d[/color]" % [int(tg["hit"]), int(w["shots"]), roundi(tg["dmgMult"])]
		elif float(_z0(vw.get("off"))) > 0:
			right = "[color=#ff8a72]offline[/color]"
		elif float(_z0(vw.get("cd"))) > 0:
			right = "[color=#7c8674]reloading[/color]"
		elif not vw["ready"]:
			right = "[color=#7c8674]fired[/color]"
		elif vw["kind"] == "flak":
			right = "[color=#7c8674]point defense[/color]"
		elif _brace_blocks_fire(su):
			right = "[color=#7c8674]braced[/color]"
		elif _gun_aimed(i):
			right = "[color=#7c8674]aimed at another target[/color]"
		elif i in ready_unaimed:
			right = "[color=#7c8674]not in volley[/color]"
		elif shot != null:
			# issue 4093: range, arc and blockers from the ghost are the rules' own read-only forecast, not redone here
			var pf: Dictionary = api.preview_fire_at(sel, i, t_id, shot)
			match str(pf.get("reject", "")):
				"range":
					right = "[color=#7c8674]out of range (%d/%d)[/color]" % [int(pf["range"]), int(vw["range"])]
				"arc":
					right = "[color=#7c8674]out of arc[/color]"
				"blocked":
					right = "[color=#7c8674]blocked[/color]"
				_:
					right = "[color=#7c8674]no shot from the ghost[/color]"
		elif not tg.get("inRange", false):
			right = "[color=#7c8674]out of range (%d hexes, range %d)[/color]" % [int(tg.get("range", 0)), int(vw["range"])]
		elif not tg.get("inArc", false):
			right = "[color=#7c8674]out of arc[/color]"
		elif not tg.get("los", false):
			right = "[color=#7c8674]blocked[/color]"
		rows += "%s  %s\n" % [str(vw["name"]), right]
		if i in firing and not tg.get("folded", false):   # issue 3111: why this hit chance, every part in plain words, adding up to the number above
			var why_source: Dictionary = gsrc.duplicate()
			why_source["sureUsed"] = tg["sureUsed"]
			var why: String = _R().hitWhyText(why_source, w, tu, float(tg.get("hit", 0)))
			why = why.replace("Weapon accuracy", "Accuracy").replace("Target evasion", "Evasion").replace("Past this gun's best range", "Past optimal range")
			rows += "[color=#a7b09d][font_size=%d]%s[/font_size][/color]\n" % [hud.s(17), why]
	if shot != null:
		# Codex on PR 1643: the side it hits and the rear arc are read from the ghost, as the damage is (issue 4093: the
		# rules' read-only forecast_at)
		var fc: Dictionary = api.forecast_at(sel, t_id, shot)
		quad = int(fc.get("quad", quad))
		rear = bool(fc.get("rear", rear))
	var shields: int = roundi(sh)
	var hull_loss: int = roundi(hull)
	var t: String = "[b]About %d damage[/b]  " % (shields + hull_loss)
	if n == 0:
		t = "[b]0 damage[/b]  " + _forecast_blocker(t_id, blockers)
	else:
		t += "[color=#92b8e8]%d to shields[/color], %d to hull" % [shields, hull_loss]
		if tv.get("braced", false):
			t += " (braced)"
	if shot != null:
		t += "\nFrom the marked hex."
	t += "\n[b]%s[/b]  [color=#a7b09d]Hull %s/%s, %s[/color]\n" % [str(tv["name"]), Words.hull_text(tv["hp"]), Words.hull_text(tv["maxHp"]), _target_defenses(tu)]
	if n == 0:
		t += "[color=#92b8e8]Shield pool %d/%d[/color]." % [int(_z0(tu.get("shp"))), int(tv["shMax"])] if float(tv["shMax"]) > 0 else "Unshielded."
	elif float(tv["shMax"]) > 0:
		t += "Hits the [color=#92b8e8][b]%s shield[/b][/color] (pool [color=#92b8e8]%d[/color]/%d, this side catches %d)%s." % [QUAD_NAME[quad], int(_z0(tu.get("shp"))), int(tv["shMax"]), int(tv["sh"][quad]), " [color=#ffad3b]down, straight to hull[/color]" if float(_z0(tu.get("shp"))) < 1 else ""]
	else:
		t += "Target is unshielded: [color=#ffad3b]every hit lands on the hull[/color]."
	if n > 0 and rear:
		t += " [color=#ffb23e]Rear arc: armor halved, +15% crit.[/color]"
	t += "\n" + rows
	# Issue 5147: an off-target enemy click while Ram is armed cancels Ram rather than aiming or planning a burn.
	var rm = _ui(sel).get("ram") if mode == "ram" else null
	if mode == "ram" and not (rm is Dictionary and str(rm.get("target", "")) == t_id):
		t += "[color=#ff8a3a]Click to cancel Ram.[/color]"
	elif n > 0:
		var action: String = "Click to aim (nothing fires yet)."
		if _fire_ready(t_id):
			var k_fire := KeyBindings.confirm_keys()
			action = ("Click again to fire or press %s." % k_fire) if _pinned_uid == t_id else ("Click to reopen the card or press %s to fire." % k_fire)
		t += "[color=#ff8a3a]%s[/color]" % action
	else:
		var am = _attack_move(t_id) if aims.is_empty() and int(su.get("moveLeft", 0)) > 0 else null
		if am != null:
			t += "[color=#ff8a3a]Click to plan a burn to a hex where your guns can fire.[/color]"
	return t


# The browser's Report a problem: the battle's facts, the errors and the log, ready to paste. Issue 3000 (Astra QA-06):
# the version is project.godot's application/config/version (it read "dev" while that line was missing), and the seed is
# the one noted when the battle began, so a report copied from the recovery menu still names it (the rules are not read
# after a halt).
func problem_report() -> Dictionary:
	var lines: Array = Array(hud.log_text.get_parsed_text().split("\n"))
	return {"version": str(ProjectSettings.get_setting("application/config/version", "dev")), "round": V.get("round"), "phase": api.phase if api != null else "",
		"seed": _report_seed, "errors": errors, "log": lines.slice(maxi(0, lines.size() - 60))}


var _report_seed = null   # the battle's seed, noted on begin (issue 3000)


func _note_report_seed(a) -> void:
	_report_seed = null
	# a battle halted while it was set up may have no board yet: world_info() would fail on it
	if a == null or not a.has_method("world_info") or a.get("R") == null or not (a.R.get("B") is Dictionary): return
	_report_seed = a.world_info().get("seed")


# The deck's orders that act at once. End ship, Undo, Confirm and the turns go through the same line as their keys.
const HUD_ORDERS: Array[String] = ["arm", "toggle_weapon", "called", "brace", "ability", "ram", "command", "role", "stance"]
const HUD_NEEDS_RULES: Array[String] = ["brace", "ability", "ram", "toggle_weapon", "called"]   # lost while the threat worker runs, so they wait as B, H and X do


# Issue 4554: one press, one sound. These orders play their own cue where they act (the pick, Undo and Cancel, Confirm, an
# armed gun, the brace lock, the Command), and one that is refused says why in a toast, so none takes the deck's plain click.
const SELF_VOICED: Array[String] = ["undo", "next", "confirm", "cancel", "pick", "arm", "toggle_weapon", "called", "close_target",
	"brace", "ability", "ram", "rotl", "rotr", "command", "ask", "role", "stance", "save_quit", "save_quit_older", "retreat", "retreat_confirm"]
const AUTO_PRESS := "auto"   # the result strip that moves on by itself: nobody pressed Continue


func _press_click() -> void:
	if sfx != null:
		sfx.play("ui_click")


# Issue 4590: what a person clicks comes in here, so the End ship button has the same guard as its keys. With no enemy left to act
# the next ship is up before the first click returns. Scripted play calls _on_action, which has never waited.
func _on_hud_action(name: String, arg) -> void:
	if name == "end":
		_clear_rev_buffer()
		if _just_handed():
			return
	_on_action(name, arg)


func _on_action(name: String, arg) -> void:
	# The pause menu still owns settings and exits, including Save and Quit.
	if _orders_paused() and (name in HUD_ORDERS or name in ["end", "undo", "next", "confirm", "cancel",
			"pick", "close_target", "rotl", "rotr", "ask", "retreat", "retreat_confirm"]):
		return
	if _rules_halt_shown and name not in ["halt_exit", "report"]:
		return
	if _deployment_api != null:
		if name == "pick":
			_pick_skill_target(str(arg))
		elif name == "ask" and arg == "skip_skill_target":
			_pick_skill_target("")
		return
	if name == "end":
		_tip_note_player_action()
		_clear_rev_buffer()
		_end_ship("button")
		return
	if name not in ["tip_ok", "tip_off", "menu", "menu_close", "opt", "log", "legend", "keys", "help"]:
		_tip_note_player_action()
	if name in ["undo", "confirm", "cancel", "close_target", "brace", "ability", "ram", "command", "ask", "role", "stance", "arm", "toggle_weapon", "called", "retreat", "retreat_confirm", "menu", "to_title", "quit"]:
		_clear_rev_buffer()
	# With a ship under way, a pick in the fleet list only opens the other ship's sheet. It keeps its place, or the click
	# before it would be void.
	var looks: bool = name == "pick" and _active_id() not in ["", str(arg)]
	if (name in (HUD_ORDERS if _inputs_waiting() else HUD_NEEDS_RULES) or (looks and _inputs_waiting())) and _queue_threat_input(_on_action.bind(name, arg)):
		return
	# The pause menu plays its own opening cue. A click here would be cut off by the pause and finish on Resume.
	if name not in SELF_VOICED and not (name == "menu" and pause_cb.is_valid()) and not (name == "continue" and arg is String and arg == AUTO_PRESS):
		_press_click()
	match name:
		"undo":
			_undo("button")
		"next":
			_next_ship("next_button")
		"confirm":
			_confirm(arg)
		"cancel":
			_cancel_step("button")
		"pick":
			_clear_rev_buffer()
			var u: Dictionary = VU.get(arg, {})
			if not u.is_empty() and not u["dead"]:
				var act := _active_id()
				if act != "" and act != str(arg):
					_press_click()   # it still opens the other ship's sheet
					inspect = str(arg)
					hud.toast("Finish the %s first (%s ends it)." % [_name(act), KeyBindings.end_ship_keys()])
					_refresh_ui()
				else:
					select(arg, "roster")
					if _usable(u):
						up_idx = _fleet_index(str(arg))
						_mark_handover()
				_on_manual_camera()
				cam.glide(_pos(arg), 0.8)
				_frame_pair(str(arg), target)
		"arm":
			_arm(int(arg))
		"toggle_weapon":
			_toggle_aim_weapon(int(arg))
		"called":
			_call_section(str(arg))
		"close_target":
			_clear_queued_inputs("cancel")
			var cid := str(arg)
			if cid != "" and ((atk != null and target == cid) or _aimed(cid)):
				# Issue 4128: closing an aimed target card drops its aim instead of leaving an invisible armed shot behind.
				_plan_step()
				if atk != null and target == cid:
					atk = null
					target = ""
				else:
					aims = aims.filter(func(a): return str(a["tid"]) != cid)
					if target == cid:
						target = "" if aims.is_empty() else str(aims[-1]["tid"])
				if plan == null and aims.is_empty() and atk == null:
					plan_steps = []
			_pinned_uid = ""
			if inspect == cid:
				inspect = ""
			_hud_unpin_target()
			_sync_input_state()
			if sfx != null:
				sfx.play("ui_cancel")
			_refresh_ui()
		"brace":
			_order("brace")
		"ability":
			if sel != "" and _can_act():
				var id := sel
				var ab := str(_sel_unit().get("ab", ""))
				if ab in ["nova", "blink"]:
					_press_click()
					if mode == ab:
						_exit_targeting_mode()
					else:
						_enter_targeting_mode(ab)
						hud.toast({"nova": "Click a hex 3 to 9 ahead for the spinal shell.", "blink": "Click an open hex within 3 to jump to."}[ab])
					_refresh_ui()
				else:
					_plan_clear()
					_exit_targeting_mode()
					plog.act("ability", {"ab": ab})
					_cmd(func(): return api.ability(id))
		"ram":
			_ram_press()
		"rotl", "rotr":
			var d := -1 if name == "rotl" else 1
			if _buffer_reversible_rotate(d):
				return
			_clear_rev_buffer()
			var turn := _turn_press()
			if not _queue_threat_input(_rotate.bind(d, turn), true, turn):
				_rotate(d, turn)
		"threat":
			threat_on = not threat_on
			_refresh_ui()
		"top":
			cam.toggle_top()
			if hud != null and is_instance_valid(hud.get("menu")):
				_open_menu(hud.menu_row())   # issue 4054 B4: the row shows the view's new state
		"speed":
			user_speed = 0.45 if user_speed >= 1.0 else 1.0
			_save_opts()
			_refresh_ui()
		"tip_ok":
			_tip_dismiss("got_it")
		"tip_off":
			_set_teaching_off(true)
		"command":
			# the game asks for a second tap to confirm the once-per-battle Command
			var now := Time.get_ticks_msec() / 1000.0
			if now - cmd_armed_t > 3.0:
				_press_click()
				cmd_armed_t = now
				hud.toast(_command_confirm_toast(_command_label()))   # issue 4042: name the button the player pressed
				_refresh_ui()
				get_tree().create_timer(3.05, true, false, true).timeout.connect(func() -> void:
					if cmd_armed_t == now:
						_refresh_ui(), CONNECT_ONE_SHOT)
			else:
				cmd_armed_t = -9.0
				_plan_clear()
				_exit_targeting_mode()
				plog.act("command")
				# issue 529: a picked "you may" skill asks yes or no first (the rules hold the prompt; answering gives the Command)
				if api.has_method("command_or_ask"):
					var gave := [""]
					_cmd(func():
						gave[0] = api.command_or_ask()
						return gave[0] != "")
					if gave[0] == "ask":   # the given Command sounds its own call
						_press_click()
				else:
					_cmd(func(): return api.command())
		"ask":
			var opt := str(arg)
			plog.act("ask " + opt)
			hud.hide_ask()
			var called := [false]
			var took := _cmd(func():
				var could: bool = api.can_command()
				var ok: bool = api.answer(opt)
				called[0] = could and not api.can_command()
				return ok)
			if took and not called[0]:   # issue 4617: the last answer gives the Command, which sounds its own call
				_press_click()
		"role":
			var rid := sel
			_plan_clear()
			_exit_targeting_mode()
			if _cmd(func(): return api.change_role(rid)):
				_press_click()
		"stance":
			var sid := sel
			var stn := str(arg)
			_plan_clear()
			_exit_targeting_mode()
			if _cmd(func(): return api.stance(sid, stn)):
				_press_click()
		"menu":
			_open_menu()
		"keys":
			_open_controls()
		"key_bindings":
			_open_key_bindings()
		"log_setting":
			_flip_log()
			_open_controls()
		"log_collapse":
			hud.set_log_preferences(hud.log_enabled, not hud.log_collapsed)
			option_changed.emit("battle_log_collapsed", hud.log_collapsed)
			_frame_planning()
		"deck_collapse":
			hud.set_deck_collapsed(not hud.deck_collapsed)
			option_changed.emit("battle_deck_collapsed", hud.deck_collapsed)
			_frame_planning()
		"grid":
			board.toggle_tactical_grid()
			_open_menu()
		"log":
			hud.toggle_log()
			_frame_planning()
		"menu_close":
			hud.hide_menu()
		"report":
			DisplayServer.clipboard_set(JSON.stringify(problem_report(), "  "))
			hud.toast("Problem report copied to the clipboard. Paste it wherever you report bugs.")
		"opt":
			_toggle_opt(str(arg))
		"to_title", "halt_exit":
			hud.hide_menu()
			sfx.stop_sting()
			ended = true
			var leaving := "recovery_quit" if name == "halt_exit" else "quit"
			result = {"result": leaving, "rounds": int(V.get("round", 0)), "errors": errors.duplicate(), "secs": Time.get_ticks_msec() / 1000.0 - t_start, "view": V}
			if name != "halt_exit": _play_log_out("quit")
			_finish(result)
		"save_quit", "save_quit_older":
			# The victory beat sets ended before its card, but the battle can still leave from the menu.
			if retiring or not round_save_cb.is_valid():
				return
			if name == "save_quit":
				_submit_round_snapshot(true)
			_check_round_write(true)
			# Save and quit is offered only while this round's save is on disk (a failed write offers the older start instead,
			# by name), so leaving never promises more than Continue will load
			if name == "save_quit" and round_on_disk != round_saved:
				_open_menu()
				return
			_press_click()
			hud.hide_menu()
			sfx.stop_sting()
			ended = true
			result = {"result": "save_quit", "rounds": int(V.get("round", 0)), "errors": errors.duplicate(), "secs": Time.get_ticks_msec() / 1000.0 - t_start, "view": V}
			_play_log_out("quit")
			_finish(result)
		"continue":
			# Leaving cuts the death tail short. Start its result sound now if the wait has not played it yet.
			var outcome := str(result.get("result", ""))
			if outcome == "win" or outcome == "loss":
				_play_result_sound(outcome == "win", _gen)
				if is_instance_valid(music):
					music.carry_sting_on_continue()
			hud.hide_end()
			_finish(result)
		"retreat":
			# Issue 4530: the prompt reads only the view, so it opens while the threat worker owns the rules (_settle_retreat waits).
			if can_retreat and not ending and not _rules_halt_shown and not busy and not thinking and not warming and not ended \
					and api != null and api.phase == "player" and hud.menu == null and not _hud_key_bindings_open():
				var cost := "Leave this battle?"
				if in_campaign:
					cost = "Return to the previous stop. Each surviving ship loses 10% of its maximum hull." + _retreat_hunter_cost()
				var obj_d = V.get("obj") if V is Dictionary else null
				if obj_d is Dictionary and obj_d.get("type") == "defend" and int(V.get("round", 0)) >= int(obj_d.get("rounds", 0)) and int(obj_d.get("hp", 0)) > 0:
					cost = "Final round of Hold the station: surviving this round wins! " + cost
				_press_click()
				hud.show_menu("Retreat?", [["Stay", "menu_close"], ["Retreat", "retreat_confirm"]], 0, cost, "retreat_prompt")
		"retreat_confirm":
			if can_retreat and not ending and not _rules_halt_shown and not busy and not thinking and not warming and not ended \
					and api != null and api.phase == "player" and hud.menu != null and hud.menu_tag == "retreat_prompt":
				_press_click()
				hud.hide_menu()
				ended = true
				_settle_retreat(_gen)
		"restart":
			_retire_audio(true)
			hud.hide_end()
			hud.hide_menu()
			args.erase("seed")
			start_default()
		"quit":
			_quit()


# Issue 4554: what a retreat gives the Hunter, read from the run that will charge it (campaign.gd finishBattle), so the prompt
# names it only when it is true. A dead Hunter, a clock that is already full or a fight outside a run adds nothing.
func _retreat_hunter_cost() -> String:
	var host = get_parent().get("campaign") if get_parent() != null else null
	var C = host.get("C") if host != null and is_instance_valid(host) else null
	if C == null or not C.has_method("hunterClockProjection") or not (C.hunterRead() is Dictionary):
		return ""
	var clock: Dictionary = C.hunterClockProjection(1)
	var strike := bool(clock["strike"])
	if float(clock["delta"]) > 0.0:
		return " The Hunter clock moves +%s%s." % [_n(clock["delta"]), " and sets off a Hunter strike" if strike else ""]
	return " It sets off a Hunter strike." if strike else ""


# ---------------------------------------------------------------- issue 529: the tree prompts

var roles_opened := false
var _deployment_api: API
const DeployGrid := preload("res://ui/battle/deploy_grid.gd")
var _deploy_grid: DeployGrid


# Deployment uses the fleet list before the board, ship views or effects are built.
func _show_skill_picker() -> void:
	var v: Dictionary = _deployment_api.view()
	var picker: Dictionary = v["skill_target"]
	var first := str(picker["picked"].get("id", ""))
	if picker.has("hexes"):
		if not is_instance_valid(_deploy_grid):
			_deploy_grid = DeployGrid.new()
			hud.add_child(_deploy_grid)
		_deploy_grid.show_zone(picker, v)
	var candidates := {}
	for t in picker["targets"]:
		candidates[t["id"]] = true
	var rows: Array = []
	for u in v["units"]:
		var picked: bool = u["id"] == first
		if picked or candidates.has(u["id"]):
			rows.append({"id": u["id"], "name": u["name"], "cls": u["cls"], "hp": u["hp"], "maxHp": u["maxHp"],
				"shp": _z0(u.get("shp")), "shMax": u["shMax"], "flag": u["flagship"], "sel": picked, "done": picked,
				"status": "Selected" if picked else "Ready"})
	hud.set_roster(rows)
	hud.show_ask({"kind": "skill_target", "key": picker["key"], "id": first, "n": picker["n"],
		"q": picker["q"] if picker.has("hexes") else picker["q"] + " Choose from your fleet below.",
		"opts": [{"id": "skip_skill_target", "n": "Skip", "d": "Skip this skill with Esc."}]})


func _pick_skill_target(id: String) -> void:
	if quitting or _deployment_api == null or not _deployment_api.pick_skill_target(id):
		return
	_finish_skill_pick(id == "")


func _finish_skill_pick(skipped: bool) -> void:
	sfx.play("ui_cancel" if skipped else "ui_click")
	if _deployment_api.phase == "deployment":
		_show_skill_picker()
	else:
		var a := _deployment_api
		_deployment_api = null
		if is_instance_valid(_deploy_grid):
			_deploy_grid.hide()
			_deploy_grid.queue_free()
			_deploy_grid = null
		hud.hide_ask()
		if LoadClock.on:
			LoadClock.mark("picker_done")
		_begin(a)


func _sync_ask() -> void:
	var a = V.get("ask")
	# Issue 4530: while an answer plays, the view still holds the prompt it answered. The refresh after playback opens a real one.
	if a is Dictionary and not ended and not busy:
		_clear_rev_buffer()
		_set_cinematic(false)   # issue 4407: a question to answer brings the deck back
		hud.show_ask(a)
	elif hud.ask_panel != null:
		hud.hide_ask()
	# the Chorus role prompt opens once, when the player first has the battle (never for the bot or a showcase)
	if not roles_opened and not bot and not showcase and not opening and not warming and not ended and api.phase == "player" and not busy and api.has_method("roles_open"):
		roles_opened = true
		_open_roles.call_deferred()


func _open_roles() -> void:
	# A deferred first redraw can reach this one-shot prompt under F9.
	var g := _gen
	while _orders_paused():
		await get_tree().process_frame
		if _stale(g) or quitting:
			return
	_cmd(func(): return api.roles_open())


func _first_player() -> String:
	for u in V.get("units", []):
		if u["side"] == "player" and not u["squadron"] and not u["dead"]:
			return str(u["id"])
	return ""


# ---------------------------------------------------------------- in-battle menu (the browser's settings menu in the top bar)

signal option_changed(key: String, value: Variant)


func _close_round_writer() -> void:
	# Every way out comes through here, also one taken after a worker's last step and before the frame that reads it.
	if round_save_cb.is_valid() and _decided():
		_submit_outcome()
	if round_status_cb.is_valid():
		round_on_disk = round_status_cb.call(true)
	round_status_cb = Callable()
	round_save_cb = Callable()
	_round_pending = false


# Issue 4590: do the rules have a result? A lethal hit sets it at once, but their phase stays "enemy" while orders are queued
# behind it: the next step only drops them. A worker still using the rules has not handed over yet, and a halted battle has no
# result to keep. A test's stand-in rules may have no battle_result.
func _decided() -> bool:
	if api == null or api.phase == "halted":
		return false
	if api.phase == "over":
		return true
	return _r_owner() == "" and api.has_method("battle_result") and api.battle_result() in ["win", "loss", "retreat"]


# Issue 4590 (RULEBOOK 9.18): a decided fight is saved as soon as the order or the enemy's step that decided it returns, before
# its last shots, the kill camera and the result card, so Save and Quit, a closed window or a crash from here on settles this
# result at Continue. It counts as one round past the last round start, as in campaign.gd save_battle_round. force: the menu is
# opening, so a write that failed is tried again.
func _submit_outcome(force := false) -> void:
	if not round_save_cb.is_valid() or api == null:
		return
	var decided := int(api.round_snap_round) + 1
	if round_saved >= decided and not (force and not _round_pending and round_on_disk < decided):
		return
	# The rules say "over" from inside the enemy's step, a moment before the worker is done with the battle.
	while _r_owner() != "":
		if not force:
			return
		OS.delay_msec(1)
	_submit_save(decided)


func _submit_round_snapshot(force := false) -> void:
	if not round_save_cb.is_valid() or api == null or quitting:
		return
	if _decided():
		_submit_outcome(force)
		return
	if ended:
		return
	if not force and not _can_act():
		return
	if int(api.round_snap_round) <= round_saved:
		return
	# The rules lock makes this wait for the enemy's step either way, and that step may decide the fight.
	while force and _r_owner() != "":
		OS.delay_msec(1)
	if _decided():
		_submit_outcome(force)
		return
	_submit_save(int(api.round_snap_round))


func _submit_save(number: int) -> void:
	round_saved = number
	if bool(round_save_cb.call()):
		if round_status_cb.is_valid():
			_round_pending = true
		else:
			round_on_disk = round_saved # synchronous callback
	elif hud != null and not quitting:
		hud.toast("This computer could not save the game (is the disk full?).")


func _check_round_write(wait := false) -> void:
	if not _round_pending or not round_status_cb.is_valid(): return
	var written: int = round_status_cb.call(wait)
	if written >= 0:
		round_on_disk = written
		_round_pending = false
		if round_on_disk < round_saved and hud != null:
			hud.toast("This computer could not save the game (is the disk full?).")


# Issue 4302 (B1): what the one pause menu needs from a battle: to stop the fight while it is open, the exits it really
# has, its own view aids, the settings it cannot change mid-fight and the battle's key list.
func pause_context() -> Dictionary:
	var view: Array = [
		["switch", "Threat Map", "battle_threat", func() -> bool: return threat_on, _apply_opt.bind("threat")],
		["switch", "Reach Hatching", "battle_danger", func() -> bool: return danger_on, _apply_opt.bind("danger")],
		["switch", "Firing Arcs", "battle_arcs", func() -> bool: return arcs_on, _apply_opt.bind("arcs")],
	]
	# Issue 4407: what the battle may draw over the board, one saved switch each.
	for row in [["Ship Rings", "ov_ship_rings"], ["Zone Outlines", "ov_zones"], ["Terrain Borders", "ov_terrain"], ["Tactical Grid", "ov_grid"], ["Ship Plates", "ov_plates"]]:
		var key: String = row[1]
		view.append(["switch", row[0], key, func() -> bool: return _ov[key], func() -> void: _set_overlay(not _ov[key], key)])
	view.append(["cycle", "Floating Combat Text", "float_text_mode", [["compact", "Compact"], ["numbers", "Numbers"], ["off", "Off"]],
		func() -> String: return _ov.float_text_mode, _set_overlay.bind("float_text_mode")])
	view.append(["switch", "Top-Down View", "battle_top", func() -> bool: return cam != null and "topdown" in cam and bool(cam.topdown), func() -> void: cam.toggle_top()])
	view.append(["switch", "Floating Battle Log", "battle_log", func() -> bool: return hud.log_enabled, _flip_log])
	return {
		"pause": true,
		"exits": _pause_exits(),
		"sections": [["Battle view", 1, view]],
		"locked": {"ai": ["", "Set before a battle starts."]},
		"note": "Enemy AI is fixed for this battle. Graphics, Cinema lighting, Battle AA and Nebula wakes change with the next one.",
		"on_change": _pause_setting_changed,
		"battle_keys": func() -> String: return hud.keys_text(),
	}


# Where this battle may leave to: "to_title", "save_quit", "save_quit_older" (this round's save is not on disk),
# "restart", or "" when a campaign battle has no save to come back to yet.
func _exit_kind() -> String:
	if external and not in_campaign:
		return "to_title"
	if in_campaign and round_save_cb.is_valid() and round_saved > 0:
		return "save_quit" if round_on_disk == round_saved else "save_quit_older"
	return "" if external else "restart"


func _older_start() -> String:
	return "Continue starts %s" % (("at round %d" % round_on_disk) if round_on_disk > 0 else "from the last checkpoint")


func _pause_exits() -> Array:
	var rows: Array = []
	match _exit_kind():
		"to_title": rows.append(["Return to Title", "", _on_action.bind("to_title", null)])
		"save_quit": rows.append(["Save and Quit", "", _on_action.bind("save_quit", null)])
		"save_quit_older": rows.append(["Quit to Title", _older_start() + ".", _on_action.bind("save_quit_older", null)])
		"restart": rows.append(["Fight Again", "", _on_action.bind("restart", null)])
	rows.append(["Copy Problem Report", "", _on_action.bind("report", null)])
	rows.append(["Quit the Game", "", _on_action.bind("quit", null)])
	return rows


# main.gd has already saved the setting and handed it to this battle (_settings_to_battle); this is what only the battle
# can bring up to date.
func _pause_setting_changed(key: String) -> void:
	match key:
		"ui_scale": hud._rebuild()
		"tips": if tips_off: _tip_dismiss("off")
		"follow": if not follow: _end_enemy_follow()
		"speed": _save_opts()
	_refresh_ui()


func _flip_log() -> void:
	hud.set_log_preferences(not hud.log_enabled, hud.log_collapsed)
	option_changed.emit("battle_log_enabled", hud.log_enabled)


func _open_menu(row := -1) -> void:
	_clear_rev_buffer()
	_submit_round_snapshot(true)
	_check_round_write(true)
	if pause_cb.is_valid():
		hud.hold_menu(pause_cb.call(pause_context()))
		return
	var items: Array = [["Resume", "menu_close"]]
	items.append(["", "---"])   # issue 4054 B4: two quiet dividers split Resume, the settings and the exits
	items.append(["Sound: %s" % ("on" if sfx.on else "off"), "opt", "sound"])
	items.append(["Speed: %s" % ("fast" if user_speed < 1.0 else "normal"), "opt", "speed"])
	items.append(["Movement: %s" % movement, "opt", "movement"])
	items.append(["Follow enemy activations: %s" % ("on" if follow else "off"), "opt", "follow"])
	items.append(["Cut-ins: %s" % {"key": "key moments", "all": "every attack", "off": "off"}.get(cine, cine), "opt", "cine"])
	items.append(["Brisk camera: %s" % ("on" if brisk_camera else "off"), "opt", "brisk_camera"])
	items.append(["Teaching tips: %s" % ("off" if tips_off else "on"), "opt", "tips"])
	items.append(["Reduce flashing: %s" % ("on" if reduce_flashing else "off"), "opt", "flash"])
	items.append(["Reduce motion: %s" % ("on" if reduce_motion else "off"), "opt", "motion"])
	items.append(["UI scale: %s" % _ui_scale_name().to_lower(), "opt", "uiscale"])   # issue 4054 B4: lower case, as every row
	items.append(["Screen shake: %s" % ("full" if shake_scale >= 1.0 else ("reduced" if shake_scale > 0.0 else "off")), "opt", "shake"])
	items.append(["Threat map: %s" % ("on" if threat_on else "off"), "opt", "threat"])
	items.append(["Reach hatching: %s" % ("on" if danger_on else "off"), "opt", "danger"])
	items.append(["Firing arcs: %s" % ("on" if arcs_on else "off"), "opt", "arcs"])
	# issue 271 (E1): the view switches that left the screen are listed here (their keys still work: Controls lists them)
	items.append(["Top-down view: %s" % ("on" if cam != null and "topdown" in cam and bool(cam.topdown) else "off"), "top"])   # issue 4054 B4: its state
	if board != null and BL.current() == "cine":
		items.append(["Tactical grid: %s" % ("on" if BL.tactical else "off"), "grid"])
	items.append(["Controls", "keys"])
	items.append(["", "---"])
	# issue 1451: back here at the start of this round. Artoo on PR 1486: when this round's save did not reach the disk, say
	# what Continue will really load instead of promising this round
	match _exit_kind():
		"to_title": items.append(["Quit to title", "to_title"])
		"save_quit": items.append(["Save and quit to title", "save_quit"])
		"save_quit_older": items.append(["Quit to title (%s)" % _older_start(), "save_quit_older"])
		"restart": items.append(["Fight again", "restart"])
	items.append(["Copy a problem report", "report"])
	items.append(["Quit the game", "quit"])
	hud.show_menu("Menu", items, row)


func _open_controls() -> void:
	hud.show_menu("Controls", [
		["Key bindings", "key_bindings"],
		["Floating battle log: %s" % ("On" if hud.log_enabled else "Off"), "log_setting"],
		["Back", "menu"],
	], -1, hud.keys_text())


func _open_key_bindings() -> void:
	if hud == null or not is_instance_valid(hud):
		return
	hud.open_key_bindings(reduce_motion, _on_battle_key_bindings_changed, _on_battle_key_bindings_closed)


func _on_battle_key_bindings_changed(overrides: Dictionary) -> void:
	option_changed.emit("key_bindings", overrides)
	_refresh_ui()


func _on_battle_key_bindings_closed() -> void:
	_refresh_ui()
	_open_controls()


const UI_SCALES := [[0.9, "Small"], [1.0, "Normal"], [1.15, "Large"], [1.3, "Larger"]]


func _ui_scale_name() -> String:
	for o in UI_SCALES:
		if is_equal_approx(float(o[0]), UiScale.player):
			return str(o[1])
	return "Normal"


func _toggle_opt(k: String) -> void:
	# issue 1559 item 18: the menu comes back on the row that was toggled, even after a UI scale rebuild threw it away
	var keep_row: int = hud.menu_row() if hud != null and is_instance_valid(hud) else -1
	_apply_opt(k)
	_open_menu(keep_row)


func _apply_opt(k: String) -> void:
	match k:
		"sound":
			sfx.set_on(not sfx.on)
			option_changed.emit("sound", sfx.on)
		"speed":
			user_speed = 0.45 if user_speed >= 1.0 else 1.0
			option_changed.emit("speed", user_speed)
		"movement":
			movement = "brisk" if movement == "cinematic" else "cinematic"
			option_changed.emit("movement", movement)
		"follow":
			follow = not follow
			if not follow:
				_end_enemy_follow()
			option_changed.emit("follow", follow)
		"cine":
			cine = {"key": "all", "all": "off", "off": "key"}.get(cine, "key")
			option_changed.emit("cine", cine)
		"brisk_camera":
			brisk_camera = not brisk_camera
			option_changed.emit("brisk_camera", brisk_camera)
		"kill_cam":
			kill_cam = not kill_cam
			option_changed.emit("kill_cam", kill_cam)
		"tips":
			_set_teaching_off(not Teaching.is_off())
		"flash":
			set_fx_opts(not reduce_flashing, shake_scale)
			option_changed.emit("reduce_flashing", reduce_flashing)
		"motion":
			reduce_motion = not reduce_motion
			set_comfort(reduce_motion, reduce_flashing, shake_scale)
			option_changed.emit("reduce_motion", reduce_motion)
		"uiscale":
			var i := 0
			for j in UI_SCALES.size():
				if is_equal_approx(float(UI_SCALES[j][0]), UiScale.player):
					i = j
			var v := float(UI_SCALES[(i + 1) % UI_SCALES.size()][0])
			UiScale.set_player(v)
			option_changed.emit("ui_scale", v)
			if hud != null and is_instance_valid(hud):
				hud._rebuild()
		"shake":
			set_fx_opts(reduce_flashing, 0.5 if shake_scale >= 1.0 else (0.0 if shake_scale > 0.0 else 1.0))
			option_changed.emit("shake", shake_scale)
		"threat":
			threat_on = not threat_on
		"danger":
			danger_on = not danger_on
		"arcs":
			arcs_on = not arcs_on
	_save_opts()
	_refresh_ui()


# ---------------------------------------------------------------- HUD refresh

# Issue 1446: the strip at the board edge where the warned reinforcements will come in, from the warning round until
# they land; asked again whenever the rules move on (the arrival hex follows that side's fleet, as the rules pick it)
var _arrival_ver := -1
var _pursuit := {}
# Issue 4407: the same edges by hex key, for the Terrain key's rows and the hover tip's words
var _arrival_keys := {}
var _arrival_side := "enemy"
var _arrival_round := 0
var _pursuit_keys := {}
var _pursuit_round := 0
var _legend_sig: String = ""; var _legend_dirty: bool = false


func _entry_state() -> Array:
	return [_arrival_keys.is_empty(), _arrival_side, _arrival_round, _pursuit_keys.is_empty(), _pursuit_round]


func _sync_arrival() -> void:
	var was := _entry_state()
	_read_arrival()
	if (was != _entry_state() or _legend_dirty) and V.has("terrain") and hud.has_method("set_legend"):
		_legend()   # the edge, terrain or drive mix changed: the key says so at once


func _read_arrival() -> void:
	if board == null or not board.has_method("set_arrival"):
		return
	if ended or showcase or not api.has_method("arrival_strip"):
		board.set_arrival({})
		_pursuit.clear()
		_arrival_keys = {}
		_pursuit_keys = {}
		if board.has_method("set_pursuit"): board.set_pursuit({})
		return
	if _arrival_ver == int(api.version):
		return
	_arrival_ver = int(api.version)
	var a: Dictionary = api.arrival_strip()
	var keys := {}
	for h in a.get("hexes", []):
		keys[board.key(int(h["q"]), int(h["r"]))] = true
	_arrival_keys = keys
	_arrival_side = str(a.get("side", "enemy"))
	_arrival_round = int(a.get("round", 0))
	board.set_arrival(keys, _arrival_side)
	_pursuit = a.get("pursuit", {})
	var rear := {}
	for h in _pursuit.get("hexes", []):
		rear[board.key(int(h.q), int(h.r))] = true
	_pursuit_keys = rear
	_pursuit_round = int(_pursuit.get("round", 0))
	if board.has_method("set_pursuit"): board.set_pursuit(rear)


# The entry edges on this board: [hex keys, name, swatch, what happens there].
func _entry_edges() -> Array:
	var out: Array = []
	if not _arrival_keys.is_empty():
		var foe := _arrival_side == "enemy"
		out.append([_arrival_keys, "Enemy reinforcements" if foe else "Allied reinforcements",
			Board.LS.ROLE["edge_arrive_enemy" if foe else "edge_arrive_ally"], "%s ships enter at this edge in round %d." % ["Enemy" if foe else "Allied", _arrival_round]])
	if not _pursuit_keys.is_empty():
		out.append([_pursuit_keys, "Pursuit entry", Board.LS.ROLE["edge_arrive_enemy"], "Enemy pursuers enter at this edge in round %d." % _pursuit_round])
	return out


func _entry_tip(hk: String) -> String:
	var lines := PackedStringArray()
	for edge: Array in _entry_edges():
		if edge[0].has(hk):
			lines.append("[b]%s[/b]\n%s" % [edge[1], edge[3]])
	return "\n".join(lines)


var _turn_label := "Battle over"   # the top bar's turn words, kept while the last death plays


# PT9 note 015: the rules are over at the killing blow, but the top bar says so only once the last ship has broken up.
func _last_beat_playing() -> bool:
	return (busy and not ended) or _pending_banner_gen == _gen or _final_visual_hold or _kill_cut_holding() or _station_falling()


# State a press reads, before the deck is drawn. The headless input check runs this same step.
func _refresh_state() -> bool:
	if _deployment_api != null or api == null or V.is_empty() or quitting or not is_instance_valid(hud):
		return false
	if thinking or _worker_owns_rules():
		return false   # Reads below lock the rules. Refresh when the worker publishes its result.
	if _show_rules_halt():
		return false
	_sync_ask()
	if sel != "" and (not VU.has(sel) or VU[sel]["dead"]):
		sel = ""
	_fill_reach()
	if not _can_act():
		reach_map.clear()
	return true


func _refresh_ui() -> void:
	if not _refresh_state():
		return
	var pend := _player_pending()
	var active := ""
	for u in V["units"]:
		if u["active"]:
			active = u["id"]
	var mine: bool = api.phase == "player" and not ended
	if not mine:
		_clear_fire_feedback()
	var turn := "Your turn (%d ready)" % pend if mine else "Enemy turn"
	var end_text := "End ship (%s)" % KeyBindings.end_ship_keys()
	if ended or api.phase == "over":
		turn = _turn_label if _last_beat_playing() else "Battle over"
	_turn_label = turn
	var command_ready: bool = api.has_method("can_command") and mine and not busy and api.can_command()
	var command: Dictionary = api.command_info() if mine and api.has_method("command_info") else {}
	hud.set_command(str(command.get("label", "Command")), command_ready, mine and _api_admiral() != "",
		command_ready and Time.get_ticks_msec() / 1000.0 - cmd_armed_t <= 3.0, _command_tip(command), bool(command.get("reserve", false)))
	_sync_arrival()
	hud.set_info(_battle_info())
	hud.set_top(int(V["round"]), turn, _objective(), end_text, mine and not busy, user_speed < 1.0, threat_on, _objective_rule())
	hud.set_hunter(_hunter_info())
	hud.set_watch(_watch_info())
	hud.set_plan(_plan_info())
	hud.set_retreat(can_retreat and not ended, not (mine and not busy))
	var rows: Array = []
	for u in V["units"]:
		if u["side"] != "player" or u["squadron"] or (u["dead"] and not views.has(u["id"])):
			continue
		var d: Dictionary = disp.get(u["id"], {"hp": u["hp"], "sh": u["sh"]})
		var status := "Lost" if u["dead"] else ("Acting" if u["active"] else ("Done" if u["activated"] else ("Up" if u["id"] == sel and mine else "Ready")))
		var view: ShipView = views.get(u["id"])
		rows.append({"id": u["id"], "name": u["name"], "cls": _class_label(u["cls"]), "code": view.code if is_instance_valid(view) else "", "hp": d["hp"], "maxHp": u["maxHp"], "sh": d["sh"], "shMax": u["shMax"], "shp": _z0(u.get("shp")), "status": status, "sel": u["id"] == sel, "done": u["activated"] or u["dead"], "flag": u["flagship"],
			"new": arrived.has(str(u["id"])) and int(arrived[str(u["id"])]) >= int(V.get("round", 0)) - 1, "danger": 0 if u["dead"] else _danger_at(u),
			"burn": int(_z0(u.get("fire"))), "move": int(u["moveLeft"]) if u.get("moveLeft") != null else int(u["mp"])})   # issue 4774: rounds of fire left, and moves left as _panel_info counts them
	hud.set_roster(rows)
	# Rebuilding or unpinning the target card clears its pill. Remember an active readout
	# before that happens, never just the last hull the pointer crossed.
	var card = hud.get("target_card")
	var live_hover: bool = _hover_uid != "" and card != null and card.hover_data.get("id") == _hover_uid
	hud.set_panel(_panel_info(not mine))
	hud.set_target(_target_info())
	if mine and not ended and _pinned_uid != "" and VU.has(_pinned_uid) and not VU[_pinned_uid]["dead"]:
		_hud_pin_target(_ship_card_info(_pinned_uid), _ship_screen_pos(_pinned_uid), _ship_keepout_box(_pinned_uid))
	else:
		_pinned_uid = ""
		_hud_unpin_target()
	# F1: the activation card (the ship that is up and how to finish it) and the phase strip
	hud.set_card(_card_info() if mine and not busy and not bot and not showcase else {})
	hud.set_playing(busy)   # The final volley keeps the sheet hidden until its batch finishes.
	if showcase or bot or ended or api.phase == "over":
		hud.set_phase("", "")
	elif mine and not busy:
		var up := sel if sel != "" else ""
		hud.set_phase("player", "[b][color=#ff8a3a]YOUR TURN[/color][/b]  ·  Round %d%s  ·  [color=#a7b09d]%d more ready[/color]" % [int(V["round"]),
			("  ·  [color=#e8eee0]%s[/color] is up" % _name(up)) if up != "" else "", maxi(0, pend - (1 if up != "" and not VU.get(up, {}).get("active", false) else 0))])
	for id in views:
		var sv = views[id]
		# the ship that is up: the Hollow Sun's ember (issue 271, R191 retires lime). An enemy volley's target is marked
		# by its hex highlight and brackets, never a ring (issue 3370 run 4; issue 1211 kept only the record). While an enemy
		# ship acts the ring is its own, also when Cinematic view is over (Astra on PR 4412).
		if _acting != "":
			sv.set_selected(id == _acting and not _cinematic_mode, Board.LS.col("select_enemy"))
		else:
			sv.set_selected(id == sel and not _cinematic_mode, EMBER_3D)
	_sync_target_silhouette()
	_sync_input_state()
	if _move_hover_locked() and hover.x != 99999 and _unit_at(hover.x, hover.y).is_empty() and is_instance_valid(board):
		board.set_hover(99999, 99999)
	_overlay()
	_tutorial()
	# A pin, a plan change or an order can replace the pill while the pointer stays still.
	if get_viewport().gui_get_hovered_control() == null and (live_hover or mode != "" or wing_sel != "" or hud.tip.visible \
			or (_hover_uid != "" and (not hud.over_ui(_ptr_pos) if _ptr_pos.x >= 0.0 and _ptr_pos.y >= 0.0 else true))):
		_sync_ship_hover(_hover_uid, _ptr_pos, card != null and card.is_pointer_over_card())


func _plan_moves(u: Dictionary) -> bool:
	return plan != null and not (int(plan.cost) == 0 and int(plan.q) == int(u["q"]) and int(plan.r) == int(u["r"]) and int(plan.f) == int(u["facing"]))


# Both buttons commit the whole plan. The last target's bearing count can be just one part of a split volley.
func _plan_verb() -> String:
	if mode == "ram":
		return "Ram"
	if atk != null and target != "":
		return "Burn and fire"
	var u := _sel_unit()
	if _plan_moves(u) or aims.is_empty():
		var turn := plan != null and int(plan.q) == int(u["q"]) and int(plan.r) == int(u["r"])
		return ("Turn" if turn else "Move") + (" here" if aims.is_empty() else " and fire")
	var guns := 0
	for a in aims:
		guns += a["guns"].size()
	if guns == 1:
		return "Fire " + str(u["weapons"][aims[0]["guns"][0]]["name"])
	return "Fire %d guns" % guns


# Issue 1589: the card's words for the open plan: the move, each pick with its expected damage from the ghost, what is still
# free, and the button that commits it all.
func _plan_text(id: String) -> Dictionary:
	var rows := PackedStringArray()
	var says := PackedStringArray()
	var u := _sel_unit()
	if _plan_moves(u):
		var tn := int(plan.get("t", 0))
		var turns := (", %d turn%s" % [tn, "" if tn == 1 else "s"]) if tn > 0 else ""
		var turn_pair := "%s/%s" % [KeyBindings.key_label(&"vs_turn_left"), KeyBindings.key_label(&"vs_turn_right")]
		if int(plan.q) == int(u["q"]) and int(plan.r) == int(u["r"]):
			rows.append("[color=#7fc4ff]Turn in place[/color]%s (%s turn the ghost)." % [turns, turn_pair])
			says.append("Turn in place.")
		else:
			rows.append("[color=#7fc4ff]Move:[/color] %d movement%s. The ghost shows where it ends and which way it faces (%s turn it)." % [int(plan.cost), turns, turn_pair])
			says.append("Move %d%s." % [int(plan.cost), turns])
	for a in aims:
		var set: Array = a["guns"]
		var volley := _volley_preview(id, set, str(a["tid"]), plan, str(a.get("sec", "")))
		var sh := 0.0
		var hl := 0.0
		for i in set:
			sh += float((volley.get(i, {}) as Dictionary).get("shield", 0))
			hl += float((volley.get(i, {}) as Dictionary).get("hull", 0))
		var at_sec := (" (%s)" % CALLED_NAME[str(a["sec"])]) if CALLED_NAME.has(str(a.get("sec", ""))) else ""   # issue 2033
		rows.append("[color=#ff8a6a]%d gun%s at %s%s:[/color] about [color=#92b8e8]%d shield[/color] and [color=#ffad3b]%d hull[/color] damage." % [set.size(), "" if set.size() == 1 else "s", _name(str(a["tid"])), at_sec, int(round(sh)), int(round(hl))])
		says.append("%d gun%s at %s%s." % [set.size(), "" if set.size() == 1 else "s", _name(str(a["tid"])), at_sec])
	var free := _red_ring_guns()
	if free > 0:
		rows.append("%d more gun%s bear%s %s. Click a highlighted enemy to assign %s." % [free, "" if free == 1 else "s", "s" if free == 1 else "", "from the ghost" if plan != null else "from here", "it" if free == 1 else "them"])
	elif aims.is_empty():
		rows.append("No gun can fire from the marked hex yet. Move or turn to line up a shot.")
	var go := "%s (%s)" % [_plan_verb(), KeyBindings.confirm_keys()]
	return {"hint": "\n".join(rows), "say": " ".join(says) if not says.is_empty() else "Planning.", "go": go}


func _still_hint(ru) -> String:
	if plan != null or atk != null or mode != "" or target != "" or wing_sel != "": return ""
	var bonus := roundi(_R().motionHit(ru))
	return "\nSTILL · Enemy hit +%d%%" % bonus if bonus > 0 else ""


static func coolant_hint(ru: Dictionary, rate: float) -> String:
	if rate <= 0: return ""
	var raw := float(ru.maxHp) * rate
	var cost := maxf(0, minf(maxf(1, JSM.jsround(raw)), ru.hp - 1))
	if is_equal_approx(cost, raw): return "Coolant -%d%% hull" % roundi(rate * 100)
	return "Coolant %s hull" % ("-" + Words.hull_text(cost) if cost > 0 else "0")


func _card_info() -> Dictionary:
	if api == null or api.phase != "player" or ended:
		return {}
	var id := _active_id()
	if id == "":
		id = sel
	if id == "" or not VU.has(id) or not _usable(VU[id]):
		var pend0 := _player_pending()
		if pend0 == 0:
			return {}
		var k_next := KeyBindings.key_label(&"vs_next_ship")
		return {"name": "Pick a ship", "tag": "YOUR TURN", "cls": "", "more": "%d ready" % pend0, "steps": [], "hint": "Click one of your ships (green ring) or press %s." % k_next,
			"say": "Pick a ship: click one of yours or press %s." % k_next,
			"buttons": [{"text": "Next ship (%s)" % k_next, "act": "next", "on": true, "big": true}]}
	var u: Dictionary = VU[id]
	var ui := _ui(id)
	var ru = api.unit(id)
	var mleft := int(u.get("moveLeft", u["mp"]))
	var speed_v := int(_z0(ru.get("speed"))) if ru != null else mleft
	var moved := ru != null and (int(_z0(ru.get("hexMoved"))) > 0 or float(ru.get("mp", 0)) < float(speed_v))
	var fired := bool(u.get("fired", false))
	var guns := 0
	var ready := 0
	for w in u["weapons"]:
		if w["kind"] == "flak":
			continue
		guns += 1
		if w["ready"]:
			ready += 1
	var bear := _red_ring_guns()
	var nothing := _nothing_left(id)
	var spent := not bool(ui.get("can_act", true))   # issue 2463: End ship lights from the same answer as the auto end
	var no_fire := _brace_blocks_fire(u)
	var braced := no_fire or (bool(u["braced"]) and bear == 0 and target == "" and aims.is_empty())   # nothing left but to end it
	var can_brace := bool(ui.get("orders", {}).get("brace", false))
	var mv_st := "now"
	var fi_st := "todo"
	var en_st := "todo"
	if no_fire:
		mv_st = "done" if moved else "off"
		fi_st = "off"
		en_st = "now"
	elif target != "":
		mv_st = "done" if moved else ("todo" if mleft > 0 else "off")
		fi_st = "now"
	elif plan != null:
		mv_st = "now"
	elif fired:
		mv_st = "now" if mleft > 0 else ("done" if moved else "off")
		fi_st = "now" if bear > 0 else "done"
		en_st = "now" if spent else "todo"
	elif mleft <= 0:
		mv_st = "done" if moved else "off"
		fi_st = "now" if bear > 0 else "off"
		en_st = "now" if spent else "todo"
	var k_confirm := KeyBindings.confirm_keys()
	var k_end := KeyBindings.end_ship_keys()
	var k_next := KeyBindings.key_label(&"vs_next_ship")
	var k_undo := KeyBindings.key_label(&"vs_undo")
	var k_brace := KeyBindings.key_label(&"vs_brace")
	var k_tl := KeyBindings.key_label(&"vs_turn_left")
	var k_tr := KeyBindings.key_label(&"vs_turn_right")
	var steps := [
		{"n": 1, "label": "Move", "detail": "%d of %d left" % [maxi(mleft, 0), maxi(speed_v, mleft)] if not fired or mleft > 0 else ("moved" if moved else "held"), "st": mv_st},
		{"n": 2, "label": "Fire", "detail": ("braced" if no_fire else ("%d of %d guns ready" % [ready, guns] + (", %d can fire now" % bear if ready > 0 else ""))), "st": fi_st},
		{"n": 3, "label": "End ship", "detail": k_end, "st": en_st}]
	var hint := ""
	var say := ""   # issue 271: the sheet's one short sentence for what to do now (the full hint is on the action's hover)
	var planned := false   # issue 4269: a plan is open and Confirm plays it, so the deck fills its commit button
	var btns: Array = []
	var clear_plan := {"text": "Clear plan (Esc)", "act": "cancel", "on": true,
		"tip": "Clear the current plan (Esc or quick right-click)."}
	if wing_sel != "" or mode in ["nova", "blink"]:
		say = "Choose a ship to strike or guard." if wing_sel != "" else ("Pick a blast centre." if mode == "nova" else "Pick a jump hex.")
		hint = say + " Esc cancels."
		var cancel_label := "Cancel wing" if wing_sel != "" else ("Cancel shell" if mode == "nova" else "Cancel jump")
		btns.append({"text": cancel_label + " (Esc)", "act": "cancel", "on": true, "primary": true, "tip": hint})
	elif nothing or ending:
		hint = "[color=#a7b09d]Nothing left to do this round: handing over to the next ship.[/color]"
		say = "Nothing left to do: handing over."
	elif braced:
		hint = "Braced: hull damage −40% until its next turn. End the ship (%s)." % k_end
		say = "Braced: hull damage -40% until its next turn."
	elif mode == "ram" and ui.get("ram") is Dictionary:
		# issue 1444: the armed ram's forecast; nothing happens until the second press
		hint = _ram_forecast(id)
		var rm: Dictionary = ui["ram"]
		say = "Ram %s: about %d hull to it, %d recoil to you. 35%% system hit." % [_name(rm["target"]), int(rm["dmg"]), int(rm["recoil"])]
		if float(rm["recoil"]) >= float(u["hp"]):
			say += " The recoil will destroy your ship."
		btns.append({"text": "%s (%s)" % [_plan_verb(), k_confirm], "act": "confirm", "on": true, "primary": true})
		btns.append({"text": "Cancel ram (Esc)", "act": "cancel", "on": true, "tip": "Stand down the ram."})
	elif target != "" and atk != null:
		say = "In reach after a " + _burn_summary() + "."
		hint = say + " Uses %d movement. The ghost marks the stop. [b]Press %s to burn and fire.[/b] Esc or right-click cancels." % [int(atk["st"].cost), k_confirm]
		btns.append({"text": "%s (%s)" % [_plan_verb(), k_confirm], "act": "confirm", "on": true, "primary": true})
		btns.append(clear_plan)
		planned = true
	elif plan != null or not aims.is_empty():
		# issue 1589: the open plan, step by step; the commit plays all of it as one event
		var pt := _plan_text(id)
		hint = pt["hint"]
		say = pt["say"]
		btns.append({"text": pt["go"], "act": "confirm", "on": true, "primary": true})
		btns.append(clear_plan)
		planned = true
	elif fired and bear > 0:
		hint = "%d gun%s still ready. Click an enemy on a red hex to target it, or end the ship (%s)." % [bear, "" if bear == 1 else "s", k_end]
		say = "%d gun%s still ready: pick another target, or end the ship." % [bear, "" if bear == 1 else "s"]
	elif fired:
		hint = "Fired. %s or end the ship (%s)." % ["It can still slip %d hex%s: click a blue hex," % [mleft, "" if mleft == 1 else "es"] if mleft > 0 else "Use its ability or ram", k_end]
		say = ("Fired. It can still slip %d hex%s." % [mleft, "" if mleft == 1 else "es"]) if mleft > 0 else "Fired."
	elif bear > 0 and mleft > 0:
		hint = "Click a blue hex to plan a move, or an enemy on a red hex to target it (ships move, then fire)." + (" %s braces instead." % k_brace if can_brace else "")
		say = "Click a blue hex to move, or an enemy on a red hex to target it."
	elif bear > 0:
		hint = "No movement left. Click an enemy on a red hex to target it, " + ("brace (%s), " % k_brace if can_brace else "") + "or end the ship (%s)." % k_end
		say = "No movement left. Click an enemy on a red hex to target it."
	elif mleft > 0:
		hint = "Click a blue hex to plan a move. The red aim hexes update for the marked hex." + (" %s braces instead." % k_brace if can_brace else "")
		say = "Click a blue hex to move. No gun can fire on an enemy from here yet."
	else:
		hint = "No movement left and no gun can fire on an enemy. Turn with %s/%s" % [k_tl, k_tr] + (", brace (%s)" % k_brace if can_brace else "") + " or end the ship (%s)." % k_end
		say = "No movement left and no gun can fire on an enemy. Turn" + (", brace" if can_brace else "") + " or end the ship."
	if not braced and can_brace:
		btns.append({"text": "Brace (%s)" % k_brace, "act": "brace", "on": true, "tip": _brace_tip(ru)})
	if u.get("ab") != null and bool(ui.get("ability", {}).get("useful", false)):
		var A = TBL.get("ABILITIES", {}).get(str(u["ab"]), {})
		btns.append({"text": str(A.get("n", u["ab"])), "act": "ability", "on": true, "tip": str(A.get("d", ""))})
	var pend := _player_pending()
	var more := pend - (0 if u["active"] else 1)
	btns.append({"text": "Next ship (%s)" % k_next, "act": "next", "on": not u["active"] and more > 0, "big": true,
		"tip": "Switch to another ready ship. Once a ship has moved or fired it stays up until it ends."})
	btns.append({"text": "End ship (%s)" % k_end, "act": "end", "on": true, "big": true, "primary": mode == "" and wing_sel == "" and plan == null and target == "",
		"tip": "This ship is done for the round%s; the enemy moves one of theirs." % ("" if u["active"] else " (it holds position)") + _still_hint(ru)})
	if not plan_steps.is_empty():
		btns.append({"text": "Step back (%s)" % k_undo, "act": "undo", "on": true,
			"tip": "Take back the last step of the plan: a target, a turn or a move. Nothing has happened yet."})
	elif bool(u.get("undo", false)):
		btns.append({"text": "Undo move (%s)" % k_undo, "act": "undo", "on": true,
			"tip": "Take back the last move or turn. Allowed until the ship fires, rams or uses an ability."})
	# Issues 3999 and 4407: what firing costs, on Confirm's hover, only when the plan fires (an aim, or Burn and fire).
	var consequence := ""
	if mode == "" and wing_sel == "" and not nothing and not ending and not no_fire and ((target != "" and atk != null) or not aims.is_empty()):
		consequence = _fire_consequence(ru, float(atk["st"].cost) if atk != null else (float(plan.get("cost", 0)) if plan != null else 0.0))
	var armed_info := {}
	if armed >= 0 and armed < u["weapons"].size() and id == sel and mode == "" and wing_sel == "" and not (no_fire or nothing or ending):
		armed_info = {"name": str(u["weapons"][armed]["name"]), "i": armed}
	return {"name": str(u["name"]), "cls": _class_label(u["cls"]), "flag": u["flagship"], "tag": "ACTING" if u["active"] else "UP",
		"more": ("%d more ready" % more) if more > 0 else "last ship this round", "steps": steps, "hint": hint, "say": say, "planned": planned, "buttons": btns, "aim": target != "" and plan == null,
		"consequence": consequence, "armed": armed_info}


# Issue 3999: what a plan that fires costs. A shot cannot be taken back (RULEBOOK 9.17), and it ends a ship's
# movement for the activation, turns in place included, except a Glasswright's, which keeps half the movement it has left
# (all of it under Vell's surge) when that is at least 1 (R396; rules postMp).
func _fire_consequence(ru, cost: float) -> String:
	if ru == null:
		return ""
	var keeps := false
	if _R().canFade(ru) and not bool(_z0(ru.get("isSq"))):
		var left := maxf(0.0, float(_z0(ru.get("mp"))) - cost)
		keeps = (left if _R().treeFullFade(ru) else floorf(left * 0.5)) >= 1.0
	return "Firing can't be undone." if keeps else "Firing ends this ship's movement and can't be undone."


# Issue 4407: the deck prints no cue beside Confirm any more; Confirm's hover says it (_fire_consequence). The name stays
# for the checks that lay a deck out with it.
static func plan_cue(_keeps_move: bool) -> String:
	return ""


const MAX_PLAY_LOGS := 50
const _PLAY_LOG_MONTH_DAYS := [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]


# Issue 5369: validate a real Gregorian timestamped battle play-log filename ("battle_YYYY-MM-DDTHH-MM-SS.json" or
# same-second "battle_YYYY-MM-DDTHH-MM-SS_<n>.json") and return its 19-char second stamp, or "" for any other file
# (strictly excluding impossible calendar dates/times, tel_battle*, custom files, and directories).
static func _play_log_stamp(fname: String) -> String:
	if not fname.begins_with("battle_") or not fname.ends_with(".json"):
		return ""
	var stem := fname.substr(7, fname.length() - 12)
	if stem.length() < 19:
		return ""
	var stamp := stem.left(19)
	for i in 19:
		var ch := stamp.unicode_at(i)
		if i == 10:
			if ch != 84: # 'T'
				return ""
		elif i == 4 or i == 7 or i == 13 or i == 16:
			if ch != 45: # '-'
				return ""
		elif ch < 48 or ch > 57: # '0'..'9'
			return ""
	if stem.length() > 19:
		if stem.unicode_at(19) != 95 or stem.length() == 20: # '_' + digits
			return ""
		for i in range(20, stem.length()):
			var ch := stem.unicode_at(i)
			if ch < 48 or ch > 57:
				return ""
	var year := stamp.substr(0, 4).to_int()
	var month := stamp.substr(5, 2).to_int()
	var day := stamp.substr(8, 2).to_int()
	var hour := stamp.substr(11, 2).to_int()
	var minute := stamp.substr(14, 2).to_int()
	var second := stamp.substr(17, 2).to_int()
	if year < 1970 or month < 1 or month > 12:
		return ""
	var is_leap := (year % 4 == 0 and year % 100 != 0) or (year % 400 == 0)
	var max_day: int = 29 if (month == 2 and is_leap) else int(_PLAY_LOG_MONTH_DAYS[month - 1])
	if day < 1 or day > max_day:
		return ""
	if hour < 0 or hour > 23 or minute < 0 or minute > 59 or second < 0 or second > 59:
		return ""
	return stamp


# Issue 5369: keep at most `keep` newest validated timestamped battle_*.json logs in `dir_path`,
# preserving tel_battle* telemetry, unrelated files, `keep_name`, and same-second ties.
static func _prune_play_logs(dir_path := "user://play_logs", keep := MAX_PLAY_LOGS, keep_name := "") -> int:
	if keep <= 0:
		return 0
	var d := DirAccess.open(dir_path)
	if d == null:
		return 0
	var entries: Array[Dictionary] = []
	d.include_hidden = false
	d.include_navigational = false
	if d.list_dir_begin() != OK:
		return 0
	var fn := d.get_next()
	while fn != "":
		if not d.current_is_dir():
			var stamp := _play_log_stamp(fn)
			if stamp != "":
				entries.append({"name": fn, "stamp": stamp})
		fn = d.get_next()
	d.list_dir_end()
	if entries.size() <= keep:
		return 0
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var sa := str(a["stamp"])
		var sb := str(b["stamp"])
		return sa < sb if sa != sb else str(a["name"]) < str(b["name"]))
	var drop_count := entries.size() - keep
	var cutoff_stamp := str(entries[drop_count]["stamp"])
	var keep_stamp := _play_log_stamp(keep_name) if keep_name != "" else ""
	var removed := 0
	for i in drop_count:
		var fname := str(entries[i]["name"])
		var stamp := str(entries[i]["stamp"])
		if fname == keep_name or stamp == cutoff_stamp or (keep_stamp != "" and stamp == keep_stamp):
			continue
		if d.remove(fname) == OK:
			removed += 1
	return removed


# F1: the play log goes three places: the battle result (campaign_host hands results to the campaign), the campaign's
# run log through tel (campaign.gd tel_battle, kept in the save), and a file per battle in user://play_logs/ for helpers
func _play_log_out(res: String) -> void:
	if showcase:
		return
	_tip_dismiss("battle_end")
	var pl: Dictionary = plog.summary(res, int(V.get("round", 0)), pace_enemy)
	result["play"] = pl
	if bot:
		return
	var host = get_parent().get("campaign") if get_parent() != null else null
	var C = host.get("C") if host != null and is_instance_valid(host) else null
	if C != null and C.has_method("tel_battle"):
		C.tel_battle(pl)
	DirAccess.make_dir_recursive_absolute("user://play_logs")
	var stamp := Time.get_datetime_string_from_system().replace(":", "-")
	var fname := "battle_%s.json" % stamp
	var suffix := 1
	while FileAccess.file_exists("user://play_logs/" + fname) and suffix < 1000:
		fname = "battle_%s_%d.json" % [stamp, suffix]
		suffix += 1
	var f := FileAccess.open("user://play_logs/" + fname, FileAccess.WRITE)
	if f != null:
		var meta := {"seed": api.world_info().get("seed") if api != null else null, "obj": (V.get("obj") as Dictionary).get("type") if V.get("obj") is Dictionary else "rout",
			"enemy": _enemy_fac(), "campaign": in_campaign}
		pl["battle"] = meta
		f.store_string(JSON.stringify(pl, " "))
		var write_err := f.get_error()
		f.close()
		if write_err == OK:
			_prune_play_logs("user://play_logs", MAX_PLAY_LOGS, fname)


func _command_label() -> String:
	return str(api.command_info().get("label", "Command")) if api != null and api.has_method("command_info") else "Command"


# Issue 4042 (audit 3878): the button reads "<Command name> [C]", so the confirm toast names that button, never "Command".
static func _command_confirm_toast(label: String) -> String:
	return "Press %s again to give the order." % label


static func _command_tip(command: Dictionary) -> String:
	if command.is_empty(): return ""
	if bool(command.get("reserve_pending", false)):
		return "Reserve Signal Key ready next round (Power 1 of 3): %s\nFires at Power 1 with no rider." % str(command.get("effect", ""))
	if command["used"]: return "Already used this battle."
	var power := int(command["power"])
	var tip := ""
	if bool(command.get("reserve", false)):
		tip = "Reserve Signal Key (Power 1 of 3): %s\nSecond Command fires at Power 1 with no rider." % str(command.get("effect", ""))
	else:
		tip = "Power %d of 3: %s" % [power, command["effect"]]
		if str(command.get("rider", "")) != "": tip += "\nRider: " + str(command["rider"])   # issue 1651
		if command["next"] != "": tip += "\nWait one round for power %d: %s" % [power + 1, command["next"]]
		else: tip += ("\nAlready at full power." if power == 3 else "\nOne more round does not raise the power.")
	var targets_text := str(command.get("targets_text", ""))
	if targets_text != "":
		tip += "\n" + targets_text
	return tip


func _brace_tip(u: Dictionary) -> String:
	if _jt(TBL.get("FAC_GATES", {}).get(u["fac"], {}).get("noBrace")):
		return "Glasswright ships cannot Brace."
	var tip := str(TBL.get("ORDERS", {}).get("brace", {}).get("d", ""))
	if _jt(u.get("fx", {}).get("wallBrace")):
		return tip + " Shield Wall covers every adjacent allied ship, even if it faces a different way."
	if u["fac"] == "sunward":
		return tip + " Also covers the most damaged adjacent ally facing the same way."
	return tip


func _class_label(cls) -> String:
	return HudModel.class_label(TBL, cls)


func _objective() -> String:
	if boss_fight:   # issue 2161 (R440, issue 1885): only the boss's death wins a boss fight, so the line says so, like the flagship line
		for u in V["units"]:
			if u["flagship"] and u["side"] == "enemy":
				return "Objective: destroy the boss %s" % u["name"]
		return "Objective: destroy the boss"
	var o = V.get("obj")
	if o == null or o.get("type") in ["rout", "ambush"]:
		var start := int(V.get("enemy_start_cp", 0))
		if start > 0 and not V.get("no_rout", false):
			return "Break fleet · %d CP now · %d CP or less" % [int(V.enemy_cp), floori(start * 0.35)]
		return "Objective: break their fleet"
	match str(o["type"]):
		"flagship":
			for u in V["units"]:
				if u["flagship"] and u["side"] == "enemy":
					return "Objective: destroy the flagship %s" % u["name"]
		"hunt":
			return "Objective: catch the flagship before it jumps (round %d/%d)" % [mini(int(V["round"]), int(o.get("rounds", 0))), int(o.get("rounds", 0))]
		"defend":
			return "Objective: hold the station through round %d (round %d/%d, integrity %d/%d)" % [int(o.get("rounds", 0)), mini(int(V["round"]), int(o.get("rounds", 0))), int(o.get("rounds", 0)), int(o.get("hp", 0)), int(o.get("hpMax", 0))]
		"intercept":
			return "Objective: destroy %d of %d transports before they escape (%d/%d)" % [int(o.get("need", 0)), int(o.get("total", 0)), int(o.get("kill", 0)), int(o.get("need", 0))]
		"break":
			# issue 4042: both can also be won by breaking the enemy fleet (rules.gd checkEndRules), so the line says so
			return "Objective: get %d ships off the east edge (%d/%d), or break their fleet" % [int(o.get("need", 0)), int(o.get("out", 0)), int(o.get("need", 0))]
		"hold":
			return "Objective: hold the relay unopposed %d/3 (them %d/3), or break their fleet" % [int(o.get("score", 0)), int(o.get("escore", 0))]
	return "Objective: break their fleet"


func _objective_rule() -> String:
	if boss_fight:
		return "Win: destroy the enemy command ship." if (_vault_boss_fight and can_retreat) else "Win: destroy the enemy command ship. You cannot retreat."
	var o = V.get("obj")
	var otype := str(o.get("type")) if o is Dictionary else "rout"
	var rout_rule := "cut enemy fleet strength to 35% CP or less"
	var cp0 := int(V.get("enemy_start_cp", 0))
	if V.get("no_rout", false):
		rout_rule = "destroy every enemy ship. This Hunter fights to the last hull"
	elif cp0 > 0:
		rout_rule = "cut the enemy fleet to %d CP or less (35%% of %d, now %d CP)" % [floori(cp0 * 0.35), cp0, int(V["enemy_cp"])]
	match otype:
		"flagship":
			return "Win: destroy the enemy flagship, or %s." % rout_rule
		"hunt":
			return "Win: destroy the enemy flagship before round %d ends." % int(o.get("rounds", 6))
		"defend":
			return "Win: keep the station intact through round %d, or %s. If it falls: forced retreat." % [int(o.get("rounds", 6)), rout_rule]
		"intercept":
			return "Win: destroy %d of %d enemy transports before they reach the red edge." % [int(o.get("need", 0)), int(o.get("total", 0))]
		"break":
			return "Win: move %d ships onto the east edge (green hexes), or %s. If too few escape: forced retreat." % [int(o.get("need", 0)), rout_rule]
		"hold":
			return "Win: start 3 rounds with a ship next to the relay and no enemy there, or %s. If they hold it 3 rounds: forced retreat." % rout_rule
	return "Win: %s." % rout_rule


func _fixed_objective_point() -> Vector3:
	var obj = V.get("obj")
	if not obj is Dictionary:
		return Vector3.INF
	var h = obj.get("hex")
	if h is Dictionary and obj.get("type") in ["hold", "defend"]:
		return board.hex_world(h.q, h.r)
	var zone := "exit" if obj.get("type") == "break" else ("texit" if obj.get("type") == "intercept" else "")
	if zone == "":
		return Vector3.INF
	var point := Vector3.ZERO
	var n := 0
	for key in board.zone_of:
		if board.zone_of[key] == zone:
			var qr: PackedStringArray = str(key).split(",")
			point += board.hex_world(int(qr[0]), int(qr[1]))
			n += 1
	return point / float(n) if n > 0 else Vector3.INF


func _moving_objective_id() -> String:
	var obj = V.get("obj")
	if obj is Dictionary and obj.get("type") in ["flagship", "hunt"]:
		for u in V.get("units", []):
			if u["side"] == "enemy" and u["flagship"] and not u["dead"]:
				return str(u["id"])
	return ""


const ABILITY_ORDER_HINTS := {
	"evasive": "Use before a risky move: gain 2 movement and 25 evasion until your next turn.",
	"reload": "Reloads torpedoes automatically when tubes are empty and off cooldown (manual if Cracked Coolant Manifold is equipped).",
	"focus": "Use before a volley to deal 30% more weapon damage this turn.",
	"surge": "Use after taking shield damage to refill all shield charge.",
	"nova": "Use against grouped enemies: hover a marked hex 3 to 9 ahead to see damage and friendly fire.",
	"ionpulse": "Use near shielded enemies: every enemy ship within 4 hexes loses half its shield charge.",
	"overburn": "Use to close the gap or set up a ram: gain 3 movement and hit 50% harder with a ram this turn.",
	"frenzy": "Use before firing on exposed hull: deal 20% more damage and heal 30% of hull damage dealt, up to 12% hull per round.",
	"regrow": "Use after taking hull damage to regrow 25% of this ship's hull and mend damaged sections.",
	"blink": "Use to bypass obstacles: pick an open hex within 3 to jump there through rocks and ships.",
	"phase": "Use before enemy fire: the next weapon attack before your next turn misses, and you gain 1 movement now.",
}


func _panel_info(player_only := false) -> Dictionary:
	if ended:
		return {}
	var id := sel if sel != "" else inspect
	if player_only and VU.get(id, {}).get("side", "") != "player":
		id = _first_player()
	if id == "" or not VU.has(id):
		return {}
	var u: Dictionary = VU[id]
	if not _api_join():
		return {}
	var ru = api.unit(id)
	var d: Dictionary = disp.get(id, {"hp": u["hp"], "sh": u["sh"]})
	var view: ShipView = views.get(id)
	var info := {"id": id, "name": u["name"], "cls": _class_label(u["cls"]), "side": u["side"], "flag": u["flagship"], "code": view.code if is_instance_valid(view) else "", "hp": d["hp"], "maxHp": u["maxHp"], "sh": d["sh"], "shMax": u["shMax"], "shp": d.get("shp", _z0(u.get("shp")))}
	var parts: Array[Dictionary] = _plate_state[id]["sections"] if _plate_state.has(id) else ShipSections.read(u)
	info["sections"] = parts
	info["section_losses"] = ShipSections.losses(parts)
	var mleft := int(u.get("moveLeft", u["mp"])) if u.get("moveLeft") != null else int(u["mp"])
	var base_sp := int(_z0(ru.get("speed")))
	var eng_pen := int(_z0((ru.get("st") if ru.get("st") is Dictionary else {}).get("engine")))
	var cur_max_sp := maxi(1, base_sp - eng_pen)
	var defenses := HudModel.target_defenses(ru, _R())
	var stats := "Hull [color=#ffad3b]%s/%s[/color]   %s\nMovement %d of %d   Turns %d" % [Words.hull_text(d["hp"]), Words.hull_text(u["maxHp"]), defenses.text, mleft, base_sp, int(u["turnsLeft"])]
	if u.get("fired", false) and mleft < int(u["mp"]):
		stats += "\n[color=#7c8674]Fired.%s[/color]" % (" Movement left: %d." % mleft if mleft > 0 else "")
	if u["braced"]:
		stats += "\n[color=#9fd4ff]Braced: hull damage −40% until its next turn.[/color]"
	if u["burning"]:
		stats += "\n[color=#f08a4b]%s[/color]" % HudModel.fire_note(u)
	if u.get("ab") == "launch":
		stats += "\nWings launch and fight automatically. Replacements use spares and fight next round."
	info["stats"] = stats
	var ws: Array = []
	var tgt := target
	var hu := _unit_at(hover.x, hover.y)
	if tgt == "" and not hu.is_empty() and hu["side"] != u["side"]:
		tgt = hu["id"]
	# #271: odds from the planned hex when a move is planned (the rules' own preview at that state), else from here
	var mine_up: bool = u["side"] == "player" and id == sel and api.phase == "player"
	var pst = _shot_state(tgt) if mine_up else null
	var burn_volley := _volley_preview(id, _shown_set(tgt), tgt, pst, _aim_sec(tgt)) if mine_up and atk != null and target == tgt else {}
	var from = _R().posView(ru, pst["q"], pst["r"], pst.get("f")) if (pst != null and ru != null) else u   # R497: the planned pose keeps a two-hex footprint
	var distance := int(_R().hdist(from, VU[tgt])) if VU.has(tgt) else -1
	# Issue 4774: degrees off the planned bow to the target, starboard positive. Null means no target, because 0 is dead ahead.
	if pst != null and ru != null:
		from["facing"] = pst["f"] if pst.get("f") != null else ru["facing"]   # posView gives a one-hex ship no facing
	var bearing = _R().relAng(from, VU[tgt]) if VU.has(tgt) else null
	for w in u["weapons"]:
		var wi := int(w["i"])
		var rw = ru["weapons"][wi]
		var right := ""
		var hit := -1
		var dmg := -1
		var why := ""
		if float(_z0(w["off"])) > 0:
			right = "offline"
		elif float(_z0(w["cd"])) > 0:
			right = "reloading %d" % int(w["cd"])
		elif pst != null and tgt != "" and _brace_blocks_fire(u):
			right = "braced"
		elif not w["ready"]:
			right = "fired"
		elif tgt != "" and u["side"] == "player" and pst == null and api.can_fire(id, wi, tgt):
			var pv := _fire_preview(id, wi, tgt)
			right = "%d%%" % int(pv["hit"])
			hit = int(pv["hit"])
			if pv.get("folded", false): why = HudModel.fold_note(pv)
			dmg = int(round(float(pv.get("shield", 0)) + float(pv.get("hull", 0))))
		elif tgt != "" and pst != null:
			# A missing Burn slot can be a rejected shot or a gun deliberately left out.
			var pa: Dictionary = burn_volley.get(wi, {})
			if pa.is_empty():
				pa = _fire_preview_at(id, wi, tgt, pst)
			if pa.has("hit"):
				right = "%d%%" % int(pa["hit"])
				hit = int(pa["hit"])
				if pa.get("folded", false): why = HudModel.fold_note(pa)
				dmg = int(round(float(pa.get("shield", 0)) + float(pa.get("hull", 0))))
			else:
				right = "ready"
				match str(pa.get("reject", "")):
					"range": why = "out of range"
					"arc": why = "out of arc"
					"blocked": why = "line blocked"
					_: why = str(pa.get("reject", "can't fire from the marked hex"))
		elif tgt != "" and u["side"] == "player" and mine_up:
			right = "ready"
			var wt := _wtarget(id, wi, tgt)
			# view() weapons carry the rules' "k" as "kind" (battle_api.gd _i_view), so this reads the right key
			if w["kind"] == "flak" and bool(wt.get("inRange", false)) and bool(wt.get("inArc", false)):
				why = "wings only"
			elif not bool(wt.get("inRange", false)):
				why = "out of range"
			elif not bool(wt.get("inArc", false)):
				why = "no enemy in arc"
			else:
				why = "line blocked"
		else:
			right = "ready"
		if why == "":
			why = right
		var arc_name = TBL.get("ARC_NAME", {}).get(str(w["arc"]), str(w["arc"]))
		var cdv := int(_z0(rw.get("cd")))
		var target_aimed_now: bool = mine_up and atk == null and tgt != "" and _aimed(tgt)
		var in_volley_now: bool = target_aimed_now and wi in _shown_set(tgt)
		var excluded_now: bool = target_aimed_now and not in_volley_now and not _gun_aimed(wi) and (hit >= 0 or why == "excluded")
		ws.append({"i": w["i"], "name": str(w["name"]), "kind": w["kind"], "range": int(rw["r"]), "distance": distance, "bearing": bearing, "desc": _weapon_desc(ru, rw, str(arc_name)), "spec": HudModel.gun_spec(_R(), ru, rw), "right": right, "ready": w["ready"], "armed": wi == armed and id == sel,
			"in_volley": in_volley_now, "excluded": excluded_now,
			"arc": str(w["arc"]), "rng": "1-%d" % int(rw["r"]), "arc_tip": "%s, range 1 to %d hexes. Turn with %s / %s to bring it to bear." % [str(arc_name), int(rw["r"]), KeyBindings.key_label(&"vs_turn_left"), KeyBindings.key_label(&"vs_turn_right")],
			"hit": hit, "dmg": dmg, "why": why, "cost": ("CD %d" % cdv) if cdv > 0 else "free"})
	info["weapons"] = ws
	# #271: the numbers the Up block and the Fire block head show
	info["arm"] = defenses.arm
	info["ev"] = defenses.ev
	info["move"] = [mleft, cur_max_sp]
	info["base_speed"] = base_sp
	info["turns"] = int(u["turnsLeft"])
	if u["side"] == "player":
		info["tag"] = "ACTING" if u["active"] else ("UP" if mine_up and not ended else "FLEET")
		info["danger"] = 0 if u["dead"] else _danger_at(u)
	else:
		info["tag"] = "ENEMY"
	if mine_up and tgt != "":
		info["fire_at"] = _name(tgt)
		info["fire_from"] = "from the planned hex" if pst != null else "from here"
	elif mine_up and pst != null and int(pst.get("gunsOf", 0)) > 0:
		info["fire_from"] = "planned hex: %d of %d guns bear" % [int(pst.get("guns", 0)), int(pst.get("gunsOf", 0))]
	var fl := PackedStringArray()
	if u["braced"]:
		fl.append("[color=#9fd4ff]Braced: hull damage −40% until its next turn.[/color]")
	if u["burning"]:
		info["fire_note"] = HudModel.fire_note(u)
		fl.append("[color=#f08a4b]%s[/color]" % info["fire_note"])
	if u.get("fired", false) and mleft < int(u["mp"]):
		fl.append("[color=#7c8674]Fired.%s[/color]" % (" Movement left: %d." % mleft if mleft > 0 else ""))
	info["flags"] = " ".join(fl)
	_panel_sheet(u, ru, info)
	if u["side"] == "player" and not u["dead"]:
		var can := _can_act() and _usable(u)
		var orders: Array = []
		var ui := _ui(id)
		orders.append({"text": "Brace (%s)" % KeyBindings.key_label(&"vs_brace"), "act": "brace", "on": can and bool(ui.get("orders", {}).get("brace", false)), "active": u["braced"], "tip": _brace_tip(ru)})
		if u.get("ab") != null and u.get("ab") != "launch":
			var ab := str(u["ab"])
			var A = TBL.get("ABILITIES", {}).get(ab, {})
			orders.append({"text": str(A.get("n", ab)), "act": "ability", "ability": ab, "cooldown": int(_z0(u.get("abCd"))), "active": mode == ab, "on": can and bool(ui.get("ability", {}).get("useful", false)), "tip": str(ABILITY_ORDER_HINTS.get(ab, A.get("d", "")))})
			if ab == "reload" and orders.back().on:
				var coolant := coolant_hint(ru, _R().rfx("coolant"))
				if coolant != "": orders.back().tip += "\n" + coolant
		# issue 1444: the Ram and Board tips carry the forecast; Ram arms on the first press and rams on the second
		var ram_tip := "Charge the first enemy dead ahead (needs a run-up)."
		if ui.get("ram") is Dictionary:
			ram_tip = _strip_bb(_ram_forecast(id, true)) + " Press once to see the run, again to ram."
		orders.append({"text": "Ram (%s)" % KeyBindings.key_label(&"vs_ram"), "act": "ram", "on": can and ui.get("ram") != null, "active": mode == "ram", "tip": ram_tip})
		# issue 1444: every ship the rules give a wing stance (carriers and Aspect of the Brood flagships) gets the buttons
		if u.get("stance") != null:
			for stn in ["strike", "screen", "hunt"]:
				orders.append({"text": "Wings: %s" % stn, "act": "stance", "arg": stn, "spares": int(_z0(ru.get("spare"))), "active": str(u.get("stance")) == stn, "on": bool(u.get("canStance")) and str(u.get("stance")) != stn and _can_act(),
					"tip": {"strike": "Wings range out and strike.", "screen": "Wings stay within 3 hexes, hunt enemy craft first, and intercept torpedoes aimed within 2 hexes.", "hunt": "Wings range 4 hexes further, +20% against crippled ships, easier to hit."}[stn]})
		if str(u.get("role", "")) != "" and u.get("role") != null:   # issue 529: Roles Assigned at Hatching, one change per battle
			var rn := str(u["role"]).capitalize()
			orders.append({"text": "Role: %s" % rn, "act": "role", "on": _can_act() and bool(u.get("canRole")),
				"tip": "This ship's role: strike +10 aim, screen +10 evasion, mend 10% stronger repair and regrowth. A ship may change its role once per battle."})
		orders.append({"text": "Turn left (%s)" % KeyBindings.key_label(&"vs_turn_left"), "act": "rotl", "on": can})
		orders.append({"text": "Turn right (%s)" % KeyBindings.key_label(&"vs_turn_right"), "act": "rotr", "on": can})
		info["orders"] = orders
	return info


# ---------------------------------------------------------------- the full ship sheet (ui3d.js refreshPanel)
const SEC_LBL := {"prow": "Fore", "mid": "Core", "eng": "Engines"}
static var _boon_d = null   # not GPU: campaign_tables.json BOON_D: boon id -> description per rarity


# a number as the browser prints it (2, not 2.0)
static func _n(x) -> String:
	if (x is float) and is_equal_approx(x, roundf(x)):
		return str(int(x))
	return str(x)

# issue #305: a lineage pick key (admiral:branch:tier:choice or admiral:cap:n) as its skill name
func _tree_name(key: String) -> String:
	var p = key.split(":")
	if p.size() < 3: return key
	var tree = TBL.get("LINEAGE_TREES", {}).get(p[0])
	if not tree is Dictionary: return key
	if p[1] == "cap":
		var c = int(p[2]); var caps = tree.get("capstones", [])
		return str(caps[c]["n"]) if c < caps.size() else key
	var t = int(p[2]); var c2 = int(p[3]) if p.size() > 3 else 0
	var br = tree.get("branches", {}).get(p[1])
	if not br is Dictionary: return key
	var tiers = br.get("tiers", [])
	if t >= tiers.size(): return key
	var pair = tiers[t]
	return str(pair[c2]["n"]) if c2 < pair.size() else key


func _weapon_desc(ru, rw, arc_name: String) -> String:
	var mul := float(ru.get("dmg", 1.0)) if _jt(ru.get("dmg")) else 1.0
	var t := "%s, %d×%d damage, range %d" % ["Turret" if str(rw.get("arc")) == "T" else arc_name, int(rw["shots"]), int(round(float(rw["dmg"]) * mul)), int(rw["r"])]
	if _jt(rw.get("pierce")):
		t += ", %d%% through shields" % int(round(float(rw["pierce"]) * 100.0))
	if _jt(rw.get("ion")):
		t += ", shreds shields"
	if float(_z0(rw.get("vsSq"))) > 1.0:
		t += ", anti-wing"
	if _jt(rw.get("cd")):
		t += ", reload %d" % int(rw["cd"])
	if float(_z0(rw.get("evMult"))) > 1.0 and rw.get("trait") not in ["rockets", "star"]:
		t += "\nTarget evasion counts %sx against this weapon." % str(rw["evMult"])
	var wt = TBL.get("WTRAITS", {}).get(str(rw.get("trait", "")))
	if _jt(rw.get("trait")) and wt is Dictionary:
		t += "\n" + str(wt.get("d", "")).capitalize().left(1) + str(wt.get("d", "")).substr(1) + "."
	return t


func _panel_sheet(u: Dictionary, ru, info: Dictionary) -> void:
	var R = _R()
	var Bs = R.B
	var T: Dictionary = ru.get("t", {}) if ru.get("t") is Dictionary else {}
	# class line: the template name, elite captain; then the captain and perks
	if not _jt(ru.get("isSq")):
		info["cls"] = str(T.get("n", _class_label(u["cls"]))) + (", elite captain" if _jt(ru.get("elite")) else "")
	var cap = u.get("captain")
	if cap is Dictionary:
		info["captain_data"] = cap
		var ranks: Array = TBL.get("CAPTAINS", {}).get(str(cap.get("fac", "sunward")), TBL.get("CAPTAINS", {}).get("sunward", {})).get("ranks", [])
		var rk := str(ranks[clampi(int(_z0(cap.get("rank"))), 0, ranks.size() - 1)]) if not ranks.is_empty() else ""
		var line := "%s %s" % [rk, str(cap.get("full_name", ""))]
		info["cap_name"] = line.strip_edges()
		for pk in cap.get("perks", []):
			var P = TBL.get("PERKS", {}).get(str(pk))
			if P is Dictionary:
				line += "  [b]%s[/b] [color=#7c8674](%s)[/color]" % [str(P.get("n", pk)), str(P.get("d", "")).trim_suffix(".")]
		info["captain"] = line.strip_edges()
	# hull by section
	if ru.get("sec") is Dictionary:
		var secs: Array = []
		for k in ["prow", "mid", "eng"]:
			var sc = ru["sec"].get(k)
			if sc is Dictionary:
				secs.append([SEC_LBL[k] + (" (out)" if float(sc.get("hp", 0)) <= 0.0 else ""), float(sc.get("hp", 0)), float(sc.get("max", 1))])
		info["secs"] = secs
	# shields in words
	if float(u["shMax"]) > 0.0:
		var sh: Array = disp.get(u["id"], {"sh": u["sh"]})["sh"]
		info["stats"] = str(info.get("stats", "")) + "\n[color=#92b8e8]Shields[/color]: pool %d of %d, +%d a turn; sides catch prow %d, port %d, starboard %d, rear %d" % [int(_z0(ru.get("shp"))), int(u["shMax"]), int(_z0(ru.get("regen"))), int(sh[0]), int(sh[3]), int(sh[1]), int(sh[2])]
	# state and faction lines (refreshPanel tr[] and battle.js factionTraitLines)
	var tr: Array = R.storyModifierLines(ru)
	if _jt(ru.get("hullRegen")):
		tr.append("Repairs %d hull each turn." % int(ru["hullRegen"]))
	var st: Dictionary = ru.get("st", {}) if ru.get("st") is Dictionary else {}
	if _jt(st.get("engine")):
		tr.append("Engines damaged (−%d speed)." % int(st["engine"]))
	if _jt(st.get("shieldOff")):
		tr.append("Shield generator offline.")
	if _jt(ru.get("evBuff")):
		tr.append("Evasive: +%d evasion." % int(ru["evBuff"]))
	if _jt(ru.get("focus")):
		tr.append("Concentrated fire: +30% damage.")
	if Bs.get("aiFocus") is Dictionary and Bs["aiFocus"].get("id") == ru.get("id") and not u["dead"]:
		tr.append("[color=#ff8a72]The enemy fleet is focusing its fire on this ship.[/color]")
	if not _jt(ru.get("isSq")):
		var fac := str(ru.get("fac", ""))
		if fac == "meridian":
			if _jt(ru.get("ripped")):
				tr.append("Links ripped out: it answers no Directorate net, no synchronized fire.")
			else:
				var anc = R.syncAnchor(ru["side"])
				var sr := int(TBL.get("SYNC_R", 3))
				if not (ru["side"] == "player" and Bs["round"] == 1 and _jt(Bs.get("cfg", {}).get("storyMods", {}).get("syncDown"))):
					tr.append("Synchronized fire lost: the flagship is gone." if not _jt(anc) else ("Sync hub: Directorate ships within %d hexes fire as one." % sr if _jt(ru.get("anchor")) else ("In sync with the flagship." if R.inSync(ru) else "Out of sync: more than %d hexes from the flagship." % sr)))
		if fac == "glasswrights" and float(u["shMax"]) > 0.0:
			tr.append("Prism charge: untouched shields refill at the start of the ship's turn. If struck, they recharge normally.")
		if fac == "chorus":
			tr.append("Feeds on kills nearby (up to %d%% hull a round)." % int(round(float(TBL.get("FEED_CAP", 0.0)) * 100.0)))
		if fac == "eclipse" and _jt(T.get("reanimate")):
			if _jt(ru.get("ripped")):
				tr.append("Links ripped out: the Archive does not answer, no restore.")
			else:
				var L = Bs.get("legion", {}).get(ru["side"]) if Bs.get("legion") is Dictionary else null
				tr.append("Reassembled this battle." if _jt(ru.get("risen")) else ("Archive restore: the highest-CP ship to fall reassembles next round." if L is Dictionary and float(L.get("used", 0)) < float(L.get("max", 0)) and not _jt(ru.get("pflag")) and not _jt(ru.get("flagship")) and not _jt(ru.get("boss")) else "Archive restore spent."))
		if ru.get("ab") == "launch" or (ru.get("fx") is Dictionary and _jt(ru["fx"].get("hive"))):
			var WS = TBL.get("WING_STANCES", {}).get(str(ru.get("stance", "strike")) if _jt(ru.get("stance")) else "strike", {})
			tr.append("Wing stance: %s. %s%s" % [str(WS.get("n", "")), str(WS.get("d", "")), ((" One free change this round." if R.canStance(ru) else " Changed this round.") if ru["side"] == "player" else "")])
			var pks: Array = R.wingPerks(ru)
			var wxp: int = int(_z0(R.g(ru["ship"].get("wingVet"), "kills"))) if ru.get("ship") is Dictionary else 0
			var thresholds: Array = TBL.get("WING_XP", [])
			var wnext := int(thresholds[pks.size()]) if pks.size() < thresholds.size() else 0
			if not pks.is_empty():
				var parts: Array = []
				for k in pks:
					var WP = TBL.get("WING_PERKS", {}).get(str(k), {})
					parts.append("%s (%s)" % [str(WP.get("n", k)), str(WP.get("d", "")).trim_suffix(".")])
				var prog := (" (%d/%d wing kills to next)" % [wxp, wnext]) if wnext > 0 else ""
				tr.append("Wing honors: " + ", ".join(parts) + "." + prog)
			elif ru.get("ship") is Dictionary and wnext > 0:
				tr.append("Wing honors: %d/%d wing kills to first honor." % [wxp, wnext])
		if _jt(ru.get("hunter")) and _jt(ru.get("hunterFlag")):
			# Issue 364: ask the campaign for the current commander instead of trusting the battle's copy, when a campaign is here.
			var host = get_parent().get("campaign") if get_parent() != null else null
			var CN = host.get("C") if host != null and is_instance_valid(host) else null
			var hunter_now = CN.hunterRead() if (CN != null and CN.has_method("hunterRead")) else null
			if not _jt(hunter_now):
				hunter_now = Bs.get("hunter")   # no campaign run (showcase or quick battle): the battle's own copy is the only source
			if _jt(hunter_now):
				tr.append("[color=#ff8a72]Your Hunter commands from this ship.[/color]")
				var kn: Array = []
				var weak: Array = hunter_now["weak"] if hunter_now.get("weak") is Array else []
				for w in (hunter_now.get("revealed") if hunter_now.get("revealed") is Array else []):
					if w in weak:
						var NW = API.hunter_entry(TBL.get("HUNTER_WEAK", {}), str(w), hunter_now.get("fac"))
						if NW == null: NW = {}
						kn.append("%s (%s)" % [str(NW.get("n", w)), str(NW.get("d", "")).trim_suffix(".")])
				if not kn.is_empty():
					tr.append("Known weaknesses: " + "; ".join(kn) + ".")
		# helm: thrusters and the faction drive (ui3d.js driveLine)
		if ru["side"] == "player":
			var MR: Dictionary = R.moveRules(ru)
			var M = TBL.get("MOVE_RULES", {}).get(fac)
			var dl := "Thrusters: sideslip %s, back off %s, pass over or under %s." % [_n(MR.get("slip")), _n(MR.get("rev")), ("+" + _n(MR.get("over"))) if _jt(MR.get("over")) else "free"]
			if M is Dictionary:
				dl += " [b]%s[/b]: %s" % [str(M.get("n", "")), str(M.get("d", ""))]
			var motion: float = R.motionHit(ru)
			if motion > 0:
				dl += " [color=#ff8a72]Has not moved: enemies get +%s to hit.[/color]" % _n(motion)
			elif motion < 0:
				dl += " [color=#59d6a8]Evasive: enemies get −%s to hit.[/color]" % _n(-motion)
			tr.append("[color=#7c8674]%s[/color]" % dl)
	if not tr.is_empty():
		info["note"] = "[font_size=%d]%s[/font_size]" % [hud.s(17), " ".join(tr)]
	# extra sections
	var extra: Array = []
	if ru["side"] == "enemy" and _jt(T.get("boss")) and TBL.get("BOSS_CMD", {}).has(str(ru.get("fac"))):
		var c = TBL["BOSS_CMD"][str(ru["fac"])]
		var when := "used" if _jt(Bs.get("cmdEUsed")) else ("strikes next round" if Bs.get("cmdENext") != null else "not yet")
		var col := "#ff8a72" if Bs.get("cmdENext") != null and not _jt(Bs.get("cmdEUsed")) else "#a7b09d"
		extra.append(["Flagship Command (%s)" % when, "[color=%s][b]%s.[/b] %s[/color]" % [col, str(c.get("n", "")), str(R.bossCmdText(c, ru["fac"]))]])
	var RUN = R.RUN
	if ru["side"] == "player" and not _jt(ru.get("isSq")) and RUN is Dictionary and ((RUN.get("boons", []) as Array).size() > 0 or (_jt(RUN.get("aspect")) and _jt(ru.get("pflag")))):
		if _boon_d == null:
			_boon_d = {}
			if FileAccess.file_exists("res://campaign/data/campaign_tables.json"):
				var J = JSON.parse_string(FileAccess.get_file_as_string("res://campaign/data/campaign_tables.json"))
				if J is Dictionary:
					var tt = J.get("tables", J)
					if tt is Dictionary and tt.get("BOON_D") is Dictionary:
						_boon_d = tt["BOON_D"]
		var bb := ""
		if _jt(ru.get("pflag")) and _jt(RUN.get("aspect")):
			var AS = TBL.get("ASPECTS", {}).get(str(RUN["aspect"]))
			if AS is Dictionary:
				bb += "[b]%s[/b] [color=#a7b09d]%s[/color]\n" % [str(AS.get("n", "")), str(AS.get("d", ""))]
		var stats: Dictionary = Bs.get("boonStats", {}) if Bs.get("boonStats") is Dictionary else {}
		for b in RUN.get("boons", []):
			var B0 = TBL.get("BOONS", {}).get(str(b.get("id")))
			if not B0 is Dictionary:
				continue
			var pat = B0.get("p") if _jt(B0.get("p")) else (B0.get("duo", [""])[0] if B0.get("duo") is Array else "")
			var pcol := str(TBL.get("PATRONS", {}).get(str(pat), {}).get("col", "#ff8a3a"))
			var dl: Array = _boon_d.get(str(b.get("id")), [])
			var d := str(dl[clampi(int(_z0(b.get("r"))), 0, dl.size() - 1)]) if not dl.is_empty() else ""
			bb += "[color=%s]▌[/color][b]%s[/b]%s [color=#a7b09d]%s[/color]\n" % [pcol, str(B0.get("n", "")), (" [b]×%d this battle[/b]" % int(stats[b["id"]])) if _jt(stats.get(b.get("id"))) else "", d]
		if bb != "":
			extra.append(["Fleet protocols", bb.strip_edges()])
	if ru["side"] == "player" and not _jt(ru.get("isSq")):
		var ts: Dictionary = Bs.get("treeStats", {}) if Bs.get("treeStats") is Dictionary else {}
		if not ts.is_empty():
			var keys = ts.keys(); keys.sort(); var tb := ""
			for key in keys:
				tb += "[b]%s[/b] [color=#d0a64b]×%d this battle[/color]\n" % [_tree_name(str(key)), int(ts[key])]
			extra.append(["Admiral lineage", tb.strip_edges()])
	if ru["side"] == "enemy":
		var F = TBL.get("FACTIONS", {}).get(str(ru.get("fac")), {})
		if F is Dictionary and str(F.get("blurb", "")) != "":
			extra.append([str(F.get("n", "")), "[color=#a7b09d]%s[/color]" % str(F["blurb"])])
	info["extra"] = extra


# ---------------------------------------------------------------- per frame: nameplates, floats, bot

var showcase_ready := false


# Issue 1777: how far the farthest board hex lies from a point (the shadow reach must cover the whole board at any zoom)
# Issue 4312: the farthest hex from anywhere is a corner of the board's outline, so only the outline is measured, and only
# when the camera's target moves.
var _board_rim := PackedVector2Array()
var _board_rim_cells := -1
var _board_far_from := Vector2.INF
var _board_far_reach := 0.0
func _board_far(p: Vector3) -> float:
	var p2 := Vector2(p.x, p.z)
	if _board_rim_cells != board.cells.size():
		_board_rim_cells = board.cells.size()
		var cells := PackedVector2Array()
		for c in board.cells:
			var w: Vector3 = board.hex_world(float(c["q"]), float(c["r"]))
			cells.append(Vector2(w.x, w.z))
		_board_rim = Geometry2D.convex_hull(cells) if cells.size() > 2 else cells
	elif p2 == _board_far_from:
		return _board_far_reach
	var far := 0.0
	for c in _board_rim:
		far = maxf(far, p2.distance_squared_to(c))
	_board_far_from = p2
	_board_far_reach = sqrt(far)
	return _board_far_reach


func _process(dt: float) -> void:
	if warming and not _preload.is_empty():
		stage.pump_prefetched_scenes()
	_watch_modals()
	if _deployment_api != null:
		return
	if LoadClock.active and not title_backdrop and not showcase and not warming and _ready_for_input():
		LoadClock.note("opening_beat_running", opening)
		_clock_opening = false
		LoadClock.first_order()   # issue 3010: the first frame this battle takes an order
	if _rules_halt_shown and not bot:
		return
	if _watch_progress(Time.get_ticks_msec() / 1000.0):
		return
	game_t += dt
	if not torp_ft.is_empty():
		_torp_ft_step(dt)
	cam.keyboard_enabled = not warming and not ended and (hud == null or (hud.menu == null and hud.get("endcard") == null and not _hud_key_bindings_open()))
	if showcase_ready and not reduce_motion:
		cam.a += dt * 0.035
	# issue 1777 (Ship Look V2): the key light's shadow reach follows the zoom, so its cascades spend their texels on the
	# ships in view (the fixed 600 spread them over empty space: soft, blocky hull shadows)
	if key_light != null and board != null and LOOK.ship_look_v2_enabled():
		key_light.directional_shadow_max_distance = LOOK.shadow_reach(float(cam.r), _board_far(cam.t))
		# issue 4212: the split layout follows the eased pose the player sees, not the radius target
		LOOK.apply_shadow_zoom(key_light, cam.eased_radius() if cam is CamRig else float(cam.r), _shadow_low)
	_step_battle_post_fx(dt)
	if world != null and world.has_method("step"):
		var live_us := _live_cpu_start()
		world.step(dt)
		_live_cpu_end(live_us, "world.step")
	_step_cut_overlays(dt)
	_step_wing_arrivals()
	if api == null:
		return
	if not quitting and _show_rules_halt() and not bot:
		return
	# The worker may be done already. Retry orders held by playback or a modal as soon as the player can act again.
	if not _threat_inputs.is_empty():
		_replay_threat_inputs(_gen)
	if not _rev_buffer.is_empty():
		_replay_rev_buffer(_gen)
	_check_round_write()
	# issue 1451: the rules packed this round's start; save it once its animations have played and the player has the turn
	_submit_round_snapshot()
	var show_up: bool = not bot and not thinking and not ended and api.phase == "player"
	var ui_us := _live_cpu_start()
	_board_marks(show_up)
	if not showcase and hud != null and hud.visible:
		# Issue 3999 (hybrid): the world marks first, so the pinned card's placement (in _ship_plates) keeps clear of the
		# planned spot; then the exposure tag takes the room left once the plates and the card are placed.
		_wave_marks(get_viewport().get_visible_rect().size)
		_ship_plates(get_viewport().get_visible_rect().size, get_viewport().get_mouse_position(), show_up)
		hud.place_wave_tag()
		_step_battle_framing()
	_live_cpu_end(ui_us, "battle.marks_and_plates")
	_float_step(dt)
	_step_tip_hesitation(_tip_real_dt(dt))


func _step_battle_post_fx(dt: float, rendering_method: Callable = RenderingServer.get_current_rendering_method) -> void:
	if str(args.get("quality", "max")) != "max":
		return
	var cinema_on := _cinema_enabled()
	if cinema_on and cam != null:
		var next_close := LOOK.cinema_ssr_close(cam.eased_radius(), _ssr_close)
		if next_close != _ssr_close:
			_ssr_close = next_close
			LOOK.battle_ssr(env, "max", V.get("units", []), true, _ssr_close)
	var hot_fracture: bool = gfx != null and gfx.has_method("has_hot_fracture") and bool(gfx.has_hot_fracture())
	if cinema_on or hot_fracture or _ssil_weight > 0.0 or LOOK.perf_old("ssil"):
		_ssil_weight = LOOK.step_battle_ssil(env, "max", cinema_on, hot_fracture, _ssil_weight, dt, reduce_flashing, rendering_method)


const ShipSections = preload("res://ui/battle/ship_section_state.gd")
const _EMPTY_PLATE_DICT := {}
var _plate_state := {}
var _plate_cam_xf := Transform3D()
var _plate_cam_proj := Projection()
var _plate_cam_vs := Vector2(-1.0, -1.0)
var _plate_cam_shift := 0.0
var _plate_cam_fov := -1.0
var _plate_cam_jolted := false
var _plate_cam_gen := 0
var _plate_pass := 0
var _plate_projections := 0
var _full_plates := 0   # issue 4312: full plates the last pass showed; only those answer a hover
var _plate_look := []


class PlateProjection:
	var generation := -1
	var checked_pass := -1
	var miss := Vector2.INF
	var wing := false
	var center: Vector3
	var facing: Basis
	var pivot: Basis
	var yaw: float
	var scale: float
	var size: Vector3
	var state: int
	var behind: bool
	var anchor: Vector2
	var lifted: Vector2
	var box: Rect2
	var box_ready: bool
	# Issue 4312: the exact pose the last check saw. While it has not changed at all, that check's answer still holds.
	var view: ShipView
	var held_root: Transform3D
	var held_tilt: Basis
	var held_slide: Vector3
	var held_guard: Vector3
	var held_lift: float
	# What the plate was last built from. quiet: a compact plate, or none because the ship is out of view (away).
	var quiet := false
	var away := false
	var plate: Plate
	var unit: Dictionary
	var base: Dictionary
	var parts: Array
	var hp: Variant
	var shp: Variant
	var regen_lock: Variant
	var generator_lost: Variant
	var urgent: Variant
	var pd: Variant
	var sync: Variant
	var odds: int

	func note(u: Dictionary, d: Dictionary, from: Dictionary, chance: int, shown: Plate, out_of_view: bool) -> void:
		quiet = true
		away = out_of_view
		plate = shown
		unit = u
		base = from
		parts = from["sections"]
		hp = d.get("hp")
		shp = d.get("shp")
		regen_lock = d.get("regenLock")
		generator_lost = from["generator_lost"]
		urgent = from.get("urgent")
		pd = from.get("pd")
		sync = from.get("sync")
		odds = chance

	# The rules give a changed ship a new row and a hit gives it a new section list; the rest is written in place.
	func unchanged(u: Dictionary, d: Dictionary, from: Dictionary, chance: int, shown: Plate) -> bool:
		if not is_same(u, unit) or not is_same(from, base) or shown != plate:
			return false
		if away:
			return shown == null or not (shown.wanted or shown.visible)
		return shown != null and shown.wanted and hp == d.get("hp") and shp == d.get("shp") and regen_lock == d.get("regenLock") \
			and is_same(from["sections"], parts) and generator_lost == from["generator_lost"] and odds == chance \
			and urgent == from.get("urgent") and pd == from.get("pd") and sync == from.get("sync")

	# The battle holds every ship directly, so a ship's own transform moves whenever its drawn one does.
	func still(sv: ShipView, gen: int) -> bool:
		return generation == gen and sv == view and sv._guard_local_offset == held_guard and sv.path_dur <= 0.0 \
			and sv._rest_s + sv.foot_shift == held_slide and yaw == sv._rest_y and scale == sv._rest_k \
			and size == Vector3(sv.L, sv.half_w, sv.half_h) \
			and sv.hull_lift + sv.band_y == held_lift and sv.transform == held_root \
			and (sv.hull_pivot.basis if is_instance_valid(sv.hull_pivot) else Basis.IDENTITY) == held_tilt

	func hold(sv: ShipView) -> void:
		view = sv
		held_root = sv.transform
		held_tilt = sv.hull_pivot.basis if is_instance_valid(sv.hull_pivot) else Basis.IDENTITY
		held_slide = sv._rest_s + sv.foot_shift
		held_guard = sv._guard_local_offset
		held_lift = sv.hull_lift + sv.band_y

	# true while the last projection still stands for this pose: untouched, or drifted less than a plate would show
	func current(sv: ShipView, gen: int) -> bool:
		if still(sv, gen):
			return true
		var tilt := sv.hull_pivot.basis if is_instance_valid(sv.hull_pivot) else Basis.IDENTITY
		if not matches(sv, sv.visual_position(), sv.global_basis, tilt, gen):
			return false
		hold(sv)
		return true

	# Measure accumulated drift since the last projection. A flown path,
	# root turn, rest-pose change or camera change always gets its exact projection.
	func matches(sv: ShipView, at: Vector3, body: Basis, tilt: Basis, gen: int) -> bool:
		return generation == gen and not sv.busy() and facing == body \
			and yaw == sv._rest_y and scale == sv._rest_k and size == Vector3(sv.L, sv.half_w, sv.half_h) \
			and pivot.get_scale().is_equal_approx(tilt.get_scale()) \
			and center.distance_squared_to(at) < 0.04 * 0.04 \
			and pivot.x.distance_squared_to(tilt.x) < 0.0002 and pivot.y.distance_squared_to(tilt.y) < 0.0002 \
			and pivot.z.distance_squared_to(tilt.z) < 0.0002


var _plate_proj_cache := {}


class BoardMark:
	var id: String
	var view: ShipView
	var cells: PackedVector2Array
	var radius: float
	var rank: int
	var footprint: bool
	var highlight: bool
	var blocked: bool
	var root: Transform3D      # issue 4312: the pose, footprint mark, length and shift the cells and radius were read from
	var length: float
	var drawn: MeshInstance3D
	var shift: Vector3
	var picked: bool
	var crit_disp: Dictionary
	var crit_max: float
	var crit_hp := -INF
	var crit_disp_gen := -1


var _mark_inputs: Array[BoardMark] = []
var _disp_gen := 0
var _marks_sort_cb := Callable(self, "_sort_board_marks")
var _marks_had_death := false
var _mark_death_excl: Array[BoardMark] = []
var _mark_death_sig: Array = []
var _mark_layouts := 0
var _mark_look := []
var _visible_frame := {}
var _frame_scale := -1.0
var _frame_area := Rect2()
var _frame_regions: Array[Rect2] = []
var _visible_regions: Array[Rect2] = []
# Issue 4312: the same clear space without the regions that lie inside another one, for the edge guides. A point is in the
# full set exactly when it is in this one, and a ray leaves both at the same place. A layout still on the move uses the
# full set; the short one is made once a layout has held for a frame.
var _guide_regions: Array[Rect2] = []
var _guide_visible: Array[Rect2] = []
var _guide_rev := 0
var _guide_short := false
var _guide_new := true
var _relay_seat := []


# One subject's edge guide, kept while the subject, the camera and the clear space are the same.
class GuideMemo:
	var unit: Dictionary
	var id: String
	var at: Vector3
	var gen := -1
	var rev := -1
	var guide := {}


var _guide_foes: Array[GuideMemo] = []
var _guide_units: Array = []
var _guide_count := -1
var _guide_goal: GuideMemo = null   # made on first use: the stage puts back a battle's objects by reference, not empty


static func _widest_regions(regions: Array[Rect2]) -> Array[Rect2]:
	var by_size := regions.duplicate()
	by_size.sort_custom(func(a: Rect2, b: Rect2) -> bool: return a.get_area() > b.get_area())
	var out: Array[Rect2] = []
	for r: Rect2 in by_size:
		var inside := false
		for wide in out:
			if wide.encloses(r):
				inside = true
				break
		if not inside:
			out.append(r)
	return out


# Empty while the subject shows in clear space.
func _edge_guide(memo: GuideMemo, at: Vector3) -> Dictionary:
	if memo.gen == _plate_cam_gen and memo.rev == _guide_rev and memo.at == at:
		return memo.guide
	if not _guide_short and not _guide_new:
		_guide_short = true
		_guide_regions = _widest_regions(_frame_regions)
		_guide_visible = _widest_regions(_visible_regions)
	memo.gen = _plate_cam_gen
	memo.rev = _guide_rev
	memo.at = at
	memo.guide = {} if cam.sees_clear(at, _guide_visible) else cam.edge_guide(at, _frame_area, _guide_regions)
	return memo.guide


# Unshaken camera pose/lens key so shake or <=1.5 deg punch avoids per-frame plate churn, bumping once on settle (issue 4928).
func _mark_camera(vs: Vector2) -> void:
	var cam_xf: Transform3D
	var cam_shift := 0.0
	var shaken := false
	if cam is CamRig:
		var rig := cam as CamRig
		cam_xf = rig.global_transform.orthonormalized()
		cam_shift = rig.screen_shift
		var vh: float = rig.get_viewport().get_visible_rect().size.y if rig.is_inside_tree() else 1080.0
		var base_h: float = -cam_shift / maxf(vh * 0.5, 1.0) * rig._cr * tan(deg_to_rad(rig.fov) * 0.5)
		shaken = rig.shake_offset != Vector2.ZERO or absf(rig.h_offset - base_h) > 1e-4 or absf(rig.v_offset) > 1e-4
	else:
		cam_xf = cam.get_camera_transform()
	var base_fov: float = cam.fov
	var punched := false
	if gfx != null and "_fov_set" in gfx:
		var fov_set := float(gfx._fov_set); var fov_base := float(gfx._fov_base)
		if fov_set >= 0.0 and is_equal_approx(base_fov, fov_set) and absf(base_fov - fov_base) <= 1.5:
			base_fov = fov_base; punched = true
	var proj_changed := not is_equal_approx(base_fov, _plate_cam_fov)
	if not punched:
		var cam_proj := cam.get_camera_projection()
		proj_changed = cam_proj != _plate_cam_proj
		if proj_changed: _plate_cam_proj = cam_proj
	var jolted := shaken or punched
	var settled := _plate_cam_jolted and not jolted
	_plate_cam_jolted = jolted
	if cam_xf != _plate_cam_xf or cam_shift != _plate_cam_shift or proj_changed or vs != _plate_cam_vs or settled:
		_plate_cam_xf = cam_xf; _plate_cam_shift = cam_shift; _plate_cam_fov = base_fov; _plate_cam_vs = vs
		_plate_cam_gen += 1


func _step_battle_framing() -> void:
	var guides: Array[Dictionary] = []
	if bot or warming or ended or quitting or retiring or _battle_modal_open() or not cine_saved.is_empty() or not torp_ft.is_empty():
		hud.set_edge_guides(guides)
		return
	# Visibility uses the actual panel edges. Follow and guide placement need padding.
	# Read the live panel rectangles once, rebuilding both region sets only on layout changes.
	var visible: Dictionary = hud.battle_frame(false, false)
	if visible != _visible_frame or hud.k != _frame_scale:
		_visible_frame = visible
		_frame_scale = hud.k
		_visible_regions = CamRig.clear_regions(visible.area, visible.covers)
		var frame: Dictionary = hud.battle_frame()
		_frame_area = frame.area
		_frame_regions = CamRig.clear_regions(frame.area, frame.covers)
		_guide_regions = _frame_regions
		_guide_visible = _visible_regions
		_guide_rev += 1
		_guide_short = false
		_guide_new = true
	else:
		_guide_new = false
	_mark_camera(_plate_cam_vs)
	if not showcase and is_instance_valid(board.relay_label):
		var seat := [board.relay_label, _plate_cam_gen, _guide_rev, board.show_zones]
		if seat != _relay_seat:
			_relay_seat = seat
			board.place_relay_label(cam, visible.covers)
	var regions := _frame_regions
	if not opening and _follow_ship != "" and cam_director.can_follow(game_t) and not (cam is CamRig and cam.manual_camera_active()) and is_instance_valid(views.get(_follow_ship)) and not views[_follow_ship].dead:
		var victim := str(aim.get("t", "")) if aim.get("a", "") == _follow_ship else ""
		var victim_hidden: bool = is_instance_valid(views.get(victim)) and not views[victim].dead and not cam.sees_clear(_pos(victim), regions)
		if victim_hidden or not cam.sees_clear(_pos(_follow_ship), regions):
			_frame_pair(_follow_ship, victim, regions)
	var objective_id := _moving_objective_id()
	var goal := _fixed_objective
	if is_instance_valid(views.get(objective_id)) and not views[objective_id].dead:
		goal = _pos(objective_id)
	if goal != Vector3.INF:
		if _guide_goal == null:
			_guide_goal = GuideMemo.new()
		# The HUD keeps the guides it is given and compares the next set with them, so each frame hands over its own copies.
		var guide := _edge_guide(_guide_goal, goal).duplicate()
		if not guide.is_empty():
			guide["objective"] = true
			guide["count"] = 0
			guides.append(guide)
	var units: Array = V.get("units", [])
	if not is_same(units, _guide_units) or units.size() != _guide_count:
		_guide_units = units
		_guide_count = units.size()
		_guide_foes.clear()
		for u in units:
			if u["side"] == "enemy" and not u["squadron"]:
				var memo := GuideMemo.new()
				memo.unit = u
				memo.id = str(u["id"])
				_guide_foes.append(memo)
	for memo in _guide_foes:
		if memo.unit["dead"] or memo.id == objective_id:
			continue
		var foe = views.get(memo.id)
		if not is_instance_valid(foe) or foe.dead or not foe.visible:
			continue
		var guide := _edge_guide(memo, (foe as ShipView).visual_position())
		if guide.is_empty():
			continue
		guide = guide.duplicate()
		var grouped := false
		for g in guides:
			if g.get("objective", false):
				continue   # issue 4302: a ship never adds itself to the objective's marker, whose count is not drawn
			if (g.at as Vector2).distance_to(guide.at) < hud.s(49):
				g["count"] += 1
				grouped = true
				break
		if not grouped:
			guide["count"] = 1
			guides.append(guide)
	hud.set_edge_guides(guides)


func _ship_plates(vs: Vector2, mouse: Vector2, show_up: bool) -> void:
	_plate_pass += 1
	_mark_camera(vs)
	var cutting := not cine_saved.is_empty()
	var kill_cut := cutting and not _cut_plate_target.is_empty()
	# Issue 4407: no plate and no bracket over a fight that is over (the last kill's own cut-in keeps its two), nor in
	# Cinematic view.
	if _cinematic_mode or (ended and not kill_cut):
		hud.plates_root.visible = false
		return
	var screen := Rect2(Vector2.ZERO, vs)
	var screen_pad := screen.grow(50.0)
	var hover_id := ""
	if not cutting and screen.has_point(mouse) and not hud.over_ui(mouse):
		var h := _ray_hex(mouse, true)
		hover_id = str(_unit_at(h.x, h.y).get("id", ""))
		if hover_id.is_empty() and _full_plates > 0:
			hover_id = hud.plates_root.hovered_ship(mouse)
	var target_box := Rect2()
	var bracket_id := ""
	var bracket_firing := false
	if not kill_cut:
		if not _fire_aim.is_empty():
			bracket_id = str(_fire_aim.get("t", ""))
			bracket_firing = true
		elif not aim.is_empty():
			bracket_id = str(aim.get("t", ""))
			bracket_firing = true
		elif target != "":
			bracket_id = target
		elif _pinned_uid != "" and VU.has(_pinned_uid) and str(VU[_pinned_uid].get("side", "")) == "enemy":
			bracket_id = _pinned_uid
	var aim_tid := str(aim.get("t", ""))
	var pinned_target_id := "" if cutting else _hud_pinned_target_id()
	var card_hover_id := ""
	if not cutting and is_instance_valid(hud) and hud.get("target_card") != null \
			and hud.target_card.hover_pill != null and hud.target_card.hover_pill.visible:
		card_hover_id = str(hud.target_card.hover_data.get("id", ""))
	var deck_id := ""
	if not cutting and hud.ledger != null and not hud.ledger.playing and hud.ledger.is_visible_in_tree():
		deck_id = str(hud.ledger.ship.get("id", ""))
	var layer: HUD.PlateLayer = hud.plates_root
	var shown_plates: Dictionary = layer.plates
	var k: float = hud.k
	# Issue 4312: everything the plates share. While it holds, a compact plate whose ship, readout and place have not
	# changed is left as it stands.
	var look := [sel, hover_id, target, aim_tid, pinned_target_id, card_hover_id, deck_id, show_up, k]
	var steady: bool = not cutting and aims.is_empty() and look == _plate_look
	_plate_look = look
	_full_plates = 0
	for id in views:
		var sv: ShipView = views[id]
		var sid := str(id)
		var u: Dictionary = VU.get(id, _EMPTY_PLATE_DICT)
		var pc: PlateProjection = _plate_proj_cache.get(id)
		if pc != null:
			if steady and pc.quiet and sid != bracket_id and not sv.dead and sv.visible \
					and (pc.checked_pass == _plate_pass or pc.current(sv, _plate_cam_gen)) \
					and pc.unchanged(u, disp.get(id, _EMPTY_PLATE_DICT), _plate_state[id], plate_odds.get(sid, -1), shown_plates.get(sid)):
				continue
			pc.quiet = false
		var cut_target: bool = kill_cut and id == _cut_plate_target
		var in_cut: bool = cut_target or (kill_cut and id == _cut_plate_attacker)
		var cut_hidden := (kill_cut and not in_cut) or (cutting and not kill_cut and _cut_overlay_alpha <= 0.0)
		if u.is_empty() or (not cut_target and (sv.dead or not sv.visible)) or cut_hidden:
			_plate_proj_cache.erase(id)
			_put_plate_away(layer, sid)
			continue
		var aimed: bool = _aimed(id) or sid == aim_tid
		var pinned_here: bool = not cutting and pinned_target_id == sid
		var hovered_by_card: bool = not cutting and card_hover_id == sid
		# Issue 4128 (#003): suppress the redundant 352 px full floating plate over the currently selected ship
		# while the bottom-left ship card already displays that selected ship's full status.
		var shown_in_deck := deck_id == sid
		var full: bool = in_cut or (not pinned_here and not hovered_by_card and not (shown_in_deck and id == sel) \
			and (id == sel or id == hover_id or id == target or aimed))
		var flags := int(id == sel) | (int(id == hover_id) << 1) | (int(aimed) << 2) | (int(full) << 3) \
			| (int(sv.dead) << 4) | (int(in_cut) << 5) | (int(hovered_by_card) << 6) | (int(pinned_here) << 7)
		if pc == null:
			pc = PlateProjection.new()
			_plate_proj_cache[id] = pc
		var refresh := pc.state != flags
		if not refresh and pc.checked_pass != _plate_pass:
			refresh = not pc.current(sv, _plate_cam_gen)
		if refresh:
			var position_3d := sv.visual_position()
			_plate_projections += 1
			pc.generation = _plate_cam_gen
			pc.miss = Vector2.INF
			pc.center = position_3d
			pc.facing = sv.global_basis
			pc.pivot = sv.hull_pivot.basis if is_instance_valid(sv.hull_pivot) else Basis.IDENTITY
			pc.yaw = sv._rest_y
			pc.scale = sv._rest_k
			pc.size = Vector3(sv.L, sv.half_w, sv.half_h)
			pc.state = flags
			pc.hold(sv)
			pc.behind = cam.is_position_behind(position_3d)
			pc.anchor = Vector2.INF
			pc.box = Rect2()
			pc.box_ready = false
			if not pc.behind:
				pc.anchor = cam.unproject_position(position_3d)
				if screen_pad.has_point(pc.anchor):
					pc.lifted = cam.unproject_position(position_3d + Vector3(0, 3.0 + sv.L * 0.18, 0))
					pc.box = _ship_hull_box(sv, vs)
					pc.box_ready = true
		var behind := pc.behind
		var ship_sp := pc.anchor
		var hull_box := pc.box
		var sp: Vector2
		if behind or not screen_pad.has_point(ship_sp):
			if not in_cut:
				_put_plate_away(layer, sid)
				if not cutting:
					pc.note(u, _EMPTY_PLATE_DICT, _plate_state[id], -1, shown_plates.get(sid), true)
				continue
			# A kill camera can frame only the wreck. Give the off-camera attacker an edge anchor.
			var edge_sp := ship_sp
			if behind:
				edge_sp = Vector2(0.0 if cam.to_local(pc.center).x < 0.0 else vs.x, vs.y * 0.5)
			elif not pc.box_ready:
				hull_box = _ship_hull_box(sv, vs)
				pc.box = hull_box
				pc.box_ready = true
			sp = edge_sp.clamp(Vector2.ZERO, vs)
		else:
			sp = ship_sp + (pc.lifted - ship_sp).limit_length((36.0 if full else 15.0) * k)
		var base_state: Dictionary = _plate_state[id]
		var friend: bool = bool(base_state["friend"])
		var d: Dictionary = disp[id] if disp.has(id) else _EMPTY_PLATE_DICT
		var up: bool = not cutting and show_up and sid == sel and friend
		var disabled: bool = bool(d.get("regenLock", false)) or bool(u.get("shieldOff", false))
		var crippled: bool = bool(u.get("engHit", false))
		if not crippled:
			var parts: Array[Dictionary] = base_state["sections"]
			for part: Dictionary in parts:
				if bool(part["lost"]):
					crippled = true
					break
		var spent: bool = bool(u.get("activated", false))
		var shield: float = float(d.get("shp", 0.0))
		var hull_fraction: float = clampf(float(d.get("hp", u["hp"])) / maxf(1.0, float(u["maxHp"])), 0.0, 1.0)
		var odds: int = int(plate_odds.get(sid, -1)) if not friend else -1   # issue 3111 run 2: the best ready gun's chance on each enemy in reach
		var priority: int = 4 if cut_target else (3 if in_cut or sid == sel else (2 if full else 0))
		# issue 4054 A8: every plate gets its hull box, so compact pips keep off the ship models too
		layer.set_ship_live(sid, sp, base_state, up, disabled, crippled, spent, shield, hull_fraction, odds,
			full, cam.r, k, priority, hull_box if not behind else Rect2())
		if full:
			_full_plates += 1
		elif not cutting:
			pc.note(u, d, base_state, plate_odds.get(sid, -1), shown_plates.get(sid), false)
		if sid == bracket_id and not kill_cut and not friend:
			target_box = _ship_target_box(sv, vs)
	if not cutting and is_instance_valid(hud) and hud.get("target_card") != null and is_instance_valid(hud.target_card) \
			and (_hud_is_target_pinned() or not hud.target_card.hover_data.is_empty()):
		var pin_id := _hud_pinned_target_id()
		var pin_sp := _ship_screen_pos(pin_id) if _hud_is_target_pinned() else Vector2.INF
		var hov_on: bool = _hover_uid != "" and not hud.target_card.hover_data.is_empty()
		var hov_sp := _ship_screen_pos(_hover_uid) if hov_on else Vector2.INF
		var pin_box := _ship_keepout_box(pin_id) if _hud_is_target_pinned() else Rect2()
		var hov_box := _ship_keepout_box(_hover_uid) if hov_on else Rect2()
		hud.update_target_card_anchors(pin_sp, hov_sp, pin_box, hov_box)
	# Seat plates against this frame's card and hover pill, including camera moves.
	var blockers: Array = hud.label_blockers()
	var keep: Rect2 = hud.wave_ghost_box()
	if keep.has_area():
		blockers = blockers.duplicate()
		blockers.append(keep)
	hud.plates_root.place(blockers, vs, hud.k, target_box, bracket_firing, -1 if keep.has_area() else hud.label_blockers_rev())


# A ship with nothing to show: its plate leaves the board. Most frames it already has.
func _put_plate_away(layer: HUD.PlateLayer, id: String) -> void:
	var plate: Plate = layer.plates.get(id)
	if plate != null and (plate.wanted or plate.visible):
		layer.set_ship_live(id, Vector2.ZERO, _EMPTY_PLATE_DICT, false, false, false, false,
			0.0, 0.0, -1, false, cam.r, hud.k, 0)


# Issue 3102: the hull's fitted box (length, beam and height, turrets included) on screen, so a full plate sits clear
# of its own ship up close instead of over a turret (Neon, Destroyer 3 at camera 26).
func _ship_hull_box(sv: ShipView, vs: Vector2) -> Rect2:
	var pivot := sv.hull_pivot.basis if is_instance_valid(sv.hull_pivot) else Basis.IDENTITY
	var b := sv.global_basis * pivot * Basis(Vector3.UP, sv._rest_y)
	return _project_hull(sv, vs, sv.visual_position(), b, sv._rest_k)


func _project_hull(sv: ShipView, vs: Vector2, center: Vector3, b: Basis, k: float) -> Rect2:
	var ax := b.x.normalized() * sv.L * k * 0.5
	var az := b.z.normalized() * sv.half_w * k
	var ay := b.y.normalized() * sv.half_h * k
	var box := Rect2()
	for ci in 8:
		var sx := -1.0 if (ci & 4) == 0 else 1.0
		var sy := -1.0 if (ci & 2) == 0 else 1.0
		var sz := -1.0 if (ci & 1) == 0 else 1.0
		var corner: Vector3 = center + ax * sx + ay * sy + az * sz
		if cam.is_position_behind(corner):
			return Rect2()
		var at: Vector2 = cam.unproject_position(corner)
		box = Rect2(at, Vector2.ZERO) if ci == 0 else box.expand(at)
	return box.intersection(Rect2(Vector2.ZERO, vs))


# Issue 3999: the deck's weapon row under the pointer. Only the fans change (the overlay redraws them); the plan, the
# aims and the armed gun stay as they are.
func _on_weapon_hover(wi: int) -> void:
	if wi == _hover_gun:
		return
	_hover_gun = wi
	if not quitting and board != null and _can_act():
		_overlay()


# Issue 3999 (Wave 2A): the world marks each frame, projected from what _overlay worked out (no rules read here): the
# planned spot's exposure tag, a thin threat arc from each enemy that can reach it, and in the enemy turn the acting ship's
# corner brackets. Nothing shows in a cut-in, a bot run or after the battle.
func _wave_marks(vs: Vector2) -> void:
	var m := {}
	if not cine_saved.is_empty() or ended or bot or _cinematic_mode:
		if is_instance_valid(_sync_line): _sync_line.hide()
	if cine_saved.is_empty() and not bot and not ended and not _cinematic_mode and api != null and cam != null:
		var focus = V.get("focus")
		if focus != null and is_instance_valid(views.get(focus)) and views[focus].visible and not views[focus].dead and VU.get(focus, {}).get("side") == "player":
			var focused := _ship_hull_box(views[focus], vs)
			if focused.has_area(): m["focus"] = focused.grow(hud.s(6))
		if not _pursuit.is_empty() and _arrival_ver == int(api.version):
			var cell = _pursuit.hexes[0]
			m["rear"] = _screen_at(board.hex_world(cell.q, cell.r, 0.6))
			m["arrival"] = "R%d · x%d" % [_pursuit.round, _pursuit.hexes.size()]
		if is_instance_valid(_sync_line) and _sync_line.visible and (busy or api.phase != "player"): _sync_line.hide()
		var shot := _locked_blast()
		if not _ghost_threat.is_empty() and (int(_ghost_threat.ver) != int(api.version) or api.phase != "player" or _ghost_threat.unit != sel or _ghost_threat.shot != shot): _ghost_threat = {}
		if not _rest_threat.is_empty() and (int(_rest_threat.ver) != int(api.version) or api.phase != "player" or _rest_threat.unit != sel or _rest_threat.shot != shot): _rest_threat = {}
		var gt: Dictionary = _ghost_threat if not _ghost_threat.is_empty() else _rest_threat
		if not busy and not thinking and not gt.is_empty():
			var gp := _screen_at(gt.world)
			if gp.is_finite():
				m["ghost"] = gp
				# Issue 3999 (hybrid, from Arm B): the spot's screen keep-out, so the pinned card and the tag stay off it
				m["ghost_box"] = _spot_screen_box(gt.get("cells", []), gp)
				if not bool(gt.get("move", true)) and is_instance_valid(views.get(sel)):
					var hbox: Rect2 = _ship_hull_box(views[sel], vs)
					if hbox.has_area(): m["ghost_box"] = hbox.merge(m["ghost_box"])
				m["exp"] = {"now": int(gt.now), "was": int(gt.was), "move": bool(gt.get("move", true)), "pending": bool(gt.get("pending", false))}
				m["lethal"] = bool(gt.lethal) or bool(gt.blast.get("lethal", false))
				if not gt.blast.is_empty(): m["blast"] = gt.blast.zone
				if not gt.chips.is_empty(): m["chips"] = gt.chips; m["tag"] = str(gt.text)
				var arcs: Array = []
				for id in gt.ids:
					var sv = views.get(id)
					if is_instance_valid(sv) and not sv.dead and sv.visible:
						var p := _screen_at(sv.visual_position())
						if p.is_finite():
							arcs.append({"id": id, "from": p, "lethal": id in gt.lethal_ids})
				m["arcs"] = arcs
		# A tall or two-hex ghost can extend well beyond the projected board cells.
		if not busy and api.phase == "player" and ghost_for == sel and is_instance_valid(ghost_hull) and ghost.visible and is_instance_valid(views.get(sel)):
			var xf := ghost.global_transform * _ghost_pose
			var box := _project_hull(views[sel], vs, xf.origin, xf.basis, xf.basis.x.length())
			if box.has_area(): m["ghost_box"] = box.merge(m.ghost_box) if m.has("ghost_box") else box
		var actor: String = hud.phase_actor_id()
		if actor != "" and is_instance_valid(views.get(actor)) and not views[actor].dead and views[actor].visible and not views[actor].busy():
			var br := _ship_target_box(views[actor], vs)
			if br.has_area():
				m["bracket"] = br
				m["actor"] = actor
	hud.set_wave_marks(m)


func _screen_at(p: Vector3) -> Vector2:
	if cam == null or cam.is_position_behind(p):
		return Vector2.INF
	return cam.unproject_position(p)


# Issue 3999 (hybrid): the planned spot on screen: each footprint hex out to its corners (board.HS), and the plan's ghost
# hull where it stands (its height band can lift it off the hexes). Starts from the spot's centre, so it is never empty.
func _spot_screen_box(cells: Array, centre: Vector2) -> Rect2:
	var box := Rect2(centre, Vector2.ZERO)
	var pts: Array = cells.duplicate()
	if plan != null and is_instance_valid(ghost) and ghost.visible:
		pts.append(ghost.global_position)
	for p: Vector3 in pts:
		for d in [Vector3.ZERO, Vector3(board.HS, 0, 0), Vector3(-board.HS, 0, 0), Vector3(0, 0, board.HS), Vector3(0, 0, -board.HS)]:
			var sp := _screen_at(p + d)
			if sp.is_finite():
				box = box.expand(sp)
	return box


func _ship_target_box(sv: ShipView, vs: Vector2) -> Rect2:
	var center := sv.visual_position()
	if cam.is_position_behind(center):
		return Rect2()
	var at: Vector2 = cam.unproject_position(center)
	var axis := _hull_half_axis(sv)
	var span := Vector2.ZERO
	for end in [center + axis, center - axis]:
		if not cam.is_position_behind(end):
			span = span.max((cam.unproject_position(end) - at).abs())
	var width := at.distance_to(cam.unproject_position(center + cam.global_basis.x * sv.L * 0.20))
	var half := span + Vector2.ONE * maxf(8.0, width)
	return Rect2(at - half, half * 2.0).intersection(Rect2(Vector2.ZERO, vs).grow(-4.0))


# the gold ring under the ship that is up breathes, so the eye finds it; a reinforcement's ring flashes on arrival
func _breathe_ring(sv, is_up: bool) -> void:
	if sv.ring == null:
		return
	if is_up:
		var k := 1.0 + 0.07 * sin(game_t * 4.0)
		sv.ring.scale = Vector3(k, 1.0, k)
	elif sv.ring.scale.x != 1.0:
		sv.ring.scale = Vector3.ONE


func _sort_board_marks(a: BoardMark, b: BoardMark) -> bool:
	return a.rank > b.rank if a.rank != b.rank else a.id < b.id


func _bind_mark_critical(mark: BoardMark, sid: String) -> void:
	mark.crit_disp_gen = _disp_gen
	mark.crit_hp = -INF
	var u: Dictionary = VU[sid] if VU.has(sid) else _EMPTY_PLATE_DICT
	var d_var: Variant = disp[sid] if disp.has(sid) else null
	var eligible := not u.is_empty() and str(u.get("side", "")) == "player" \
		and not bool(u.get("squadron", false)) and str(u.get("cls", "")) != "Squadron" \
		and d_var is Dictionary and (d_var as Dictionary).has("hp")
	mark.crit_max = float(u.get("maxHp", 0.0)) if eligible else 0.0
	mark.crit_disp = d_var as Dictionary if eligible else _EMPTY_PLATE_DICT
	if not eligible and mark.view != null:
		mark.view.set_critical_hull(false)


func _board_marks(show_up: bool) -> void:
	var shown: Array[BoardMark] = []
	var dirty := false
	var death_sig: Array = []
	var death_count := 0
	var count := 0
	var pulse: BoardMark
	var old_radius := 0.0
	var hud_vis := hud != null and hud.visible
	var zoom_alpha := smoothstep(55.0, 75.0, cam._cr)
	var player_firing := not _fire_aim.is_empty()
	var fire_tid := str(_fire_aim.get("t", ""))
	var aim_tid := str(aim.get("t", ""))
	# Issue 3540: fade firing-arc ribbons out on close zoom alongside ship rings so they never slice across ships at cam 26.
	if _fan_edge_mat != null:
		_fan_edge_mat.albedo_color.a = zoom_alpha
	if is_instance_valid(fan_root):
		fan_root.visible = zoom_alpha > 0.001
	if is_instance_valid(efan_root):
		efan_root.visible = zoom_alpha > 0.001
	# Issue 4312: everything the marks share. While it holds, a ship that has not moved or been picked keeps its row.
	var look := [sel, target, aim_tid, fire_tid, _pinned_uid, hud_vis, player_firing]
	var steady := look == _mark_look
	_mark_look = look
	for id in views:
		var sv: ShipView = views[id]
		var sid := str(id)
		if sv.dead or zoom_alpha <= 0.0 or sv._board_mark_alpha != zoom_alpha:
			sv.step_board_mark_alpha(game_t, zoom_alpha)
		if sv.dead:
			_retire_dead_plate(sid, sv)
			if zoom_alpha > 0.0 and sv.visible and gfx != null:
				var dying = gfx.ship(sid)
				if dying != null and dying.has_meta("death_start") and (not dying.death_fx_done or dying.death_core_pending):
					# Keep the footprint clear through the split and pending core, even when the live mesh is hidden.
					var center: Vector3 = dying.to_world(dying.hull.c)
					var half_span := 0.5 * Vector3(dying.hull.L, dying.hull.H, dying.hull.W).length()
					if death_count == _mark_death_excl.size():
						_mark_death_excl.append(BoardMark.new())
					var exclusion := _mark_death_excl[death_count]
					death_count += 1
					var dcells := sv.mark_cells() if sv.foot_shift.x > 0.0 else PackedVector2Array([Vector2(center.x, center.z)])
					exclusion.cells = dcells
					exclusion.radius = half_span
					shown.append(exclusion)
					death_sig.append(sid)
					death_sig.append(dcells)
					death_sig.append(half_span)
			continue
		var is_up: bool = show_up and id == sel and not player_firing
		if is_up or (sv.ring != null and sv.ring.scale.x != 1.0):
			_breathe_ring(sv, is_up)
		if showcase or warming or not sv.visible or sv.marker == null or sv.ring == null:
			continue
		if steady and count < _mark_inputs.size():
			var kept := _mark_inputs[count]
			if kept.view == sv and kept.drawn == sv.marker and not kept.highlight and kept.picked == sv.has_highlight() \
					and kept.shift == sv.foot_shift and kept.length == sv.L and sv.global_transform == kept.root:
				count += 1
				continue
		var selected := sv.has_highlight()
		var rank: int = 3 if aim_tid == sid else (2 if sid == sel else int(selected))
		var highlight := not player_firing and selected
		var pinned_enemy := sid == _pinned_uid and VU.has(sid) and str(VU[sid].get("side", "")) == "enemy"
		var hide_target_foot := (sid == target or sid == fire_tid or pinned_enemy) and hud_vis
		var footprint := not player_firing and not highlight and not hide_target_foot
		if count == _mark_inputs.size():
			_mark_inputs.append(BoardMark.new())
		var mark := _mark_inputs[count]
		count += 1
		# A ship that has not moved keeps its cells and its footprint's size. Only the highlight ring breathes.
		var root_xf := sv.global_transform
		var moved: bool = mark.view != sv or root_xf != mark.root or sv.marker != mark.drawn or sv.foot_shift != mark.shift or sv.L != mark.length
		var radius := mark.radius
		if moved or highlight or mark.highlight:
			radius = sv.mark_radius(highlight)
		var cells := mark.cells
		mark.picked = selected
		if moved:
			mark.root = root_xf
			mark.drawn = sv.marker
			mark.shift = sv.foot_shift
			mark.length = sv.L
			# Avoid building a packed array when the ship root and heading have not moved.
			var stern := root_xf.origin
			if sv.foot_shift.x > 0.0:
				var bow := sv.to_global(sv.foot_shift * 2.0)
				if cells.size() != 2 or cells[0] != Vector2(stern.x, stern.z) or cells[1] != Vector2(bow.x, bow.z):
					cells = sv.mark_cells()
			elif cells.size() != 1 or cells[0] != Vector2(stern.x, stern.z):
				cells = sv.mark_cells()
		var fresh := mark.view != sv or mark.id != sid
		if fresh or mark.rank != rank or mark.highlight != highlight \
				or mark.footprint != footprint or mark.cells != cells:
			dirty = true
			mark.view = sv
			mark.id = sid
			mark.rank = rank
			mark.highlight = highlight
			mark.footprint = footprint
			mark.cells = cells
			if fresh:
				mark.crit_disp_gen = -1
		if mark.radius != radius:
			if pulse != null:
				dirty = true
			pulse = mark
			old_radius = mark.radius
			mark.radius = radius
	if death_sig != _mark_death_sig:
		_mark_death_sig = death_sig
		dirty = true
	_marks_had_death = death_count > 0
	if count != _mark_inputs.size():
		_mark_inputs.resize(count)
		dirty = true
	# The selected ring breathes. Only its own pairs can change when just one radius moves.
	if not dirty and pulse != null:
		for other in _mark_inputs:
			if other != pulse and _marks_overlap(pulse.cells, old_radius, other) != _marks_overlap(pulse.cells, pulse.radius, other):
				dirty = true
				break
	if dirty:
		_mark_layouts += 1
		var ordered := _mark_inputs.duplicate()
		ordered.sort_custom(_marks_sort_cb)
		for mark: BoardMark in ordered:
			mark.blocked = false
			if not mark.footprint and not mark.highlight:
				continue
			for other in shown:
				if _marks_overlap(mark.cells, mark.radius, other):
					mark.blocked = true
					break
			if not mark.blocked:
				shown.append(mark)
	# Reapply even on a cache hit: zero alpha hides both meshes, and selection can reset the ring.
	var rings_on: bool = _ov.ov_ship_rings and not _cinematic_mode   # issue 4407
	var disp_gen := _disp_gen
	for mark in _mark_inputs:
		if mark.crit_disp_gen != disp_gen:
			_bind_mark_critical(mark, mark.id)
		if mark.crit_max > 0.0:
			var hp := float(mark.crit_disp["hp"])
			if hp != mark.crit_hp:
				mark.crit_hp = hp
				mark.view.set_critical_hull(hp > 0.0 and 4.0 * hp <= mark.crit_max)
		mark.view.set_mark_visibility(rings_on and mark.footprint and not mark.blocked, rings_on and mark.highlight and not mark.blocked)


func _marks_overlap(cells: PackedVector2Array, radius: float, other: BoardMark) -> bool:
	var other_cells := other.cells
	var other_radius := other.radius
	var reach := radius + other_radius
	if cells.size() > 1 or other_cells.size() > 1:
		# Neighbouring rules hexes may touch but never erase each other's marks. Keep a one-hex death's full extent.
		var cap := HEX_REACH * 0.5 - 0.02
		reach = minf(radius, cap) + (other_radius if other.view == null and other_cells.size() == 1 else minf(other_radius, cap))
	var reach2 := reach * reach
	for a in cells:
		for b in other_cells:
			if a.distance_squared_to(b) < reach2:
				return true
	return false


# floating numbers, the bot's turn and its trace: every frame, plates or not
func _float_step(dt: float) -> void:
	for i in range(floats.size() - 1, -1, -1):
		var f: Dictionary = floats[i]
		f.t += dt
		var lbl: Label = f.lbl
		var quiet := bool(f.get("quiet", false))
		var r: float = f.t if quiet else float(f.get("rise_from", 0.0))
		var under := bool(f.get("under", false))
		var lift: float = 0.0 if under else 2.0 * (1.0 - exp(-r * 8.0)) + (f.t - r) * 6.0
		var wp: Vector3 = (f.pos as Vector3) + Vector3(0, 4.0 + lift, 0)
		lbl.visible = not cam.is_position_behind(wp)
		var fp := cam.unproject_position(wp)
		var pc = hud.plates.get(str(f.get("id", ""))) if f.has("id") else null
		if under:
			# issue 4054 A7: hangs just under the struck ship's plate (or its own hull when no plate shows), never rising
			if pc != null and is_instance_valid(pc) and (pc as Control).visible:
				var pr: Rect2 = (pc as Control).get_rect()
				lbl.position = Vector2(pr.get_center().x - lbl.size.x * 0.5, pr.end.y + 2.0 * hud.k)
			else:
				lbl.position = fp - Vector2(lbl.size.x * 0.5, 0.0)
		elif pc != null and is_instance_valid(pc) and (pc as Control).visible:
			# a ship's numbers start above its name plate and rise from there, never across it (run 2 pictures)
			var plate_rect: Rect2 = (pc as Control).get_rect()
			var base := minf(fp.y + lbl.size.y * 0.5, plate_rect.position.y - 4.0 * hud.k)
			lbl.position = Vector2(clampf(fp.x, plate_rect.position.x, plate_rect.end.x) - lbl.size.x * 0.5, base - lbl.size.y + f.dy)
		else:
			lbl.position = fp - lbl.size * 0.5 + Vector2(0, f.dy)
		var f_end := float(f.get("end", 1.6))
		# The HUD's separate callout layer stays outside the cut fade (issue 2194).
		lbl.modulate.a = clampf(f_end - f.t, 0.0, 1.0)
		if f.t > f_end:
			lbl.queue_free()
			floats.remove_at(i)
	# Issue 3540: keep simultaneous combat floats on the same ship (hull, shield, Fire on deck) vertically separated.
	var placed: Array[Rect2] = []
	for f: Dictionary in floats:
		var lbl: Label = f.lbl
		if not is_instance_valid(lbl) or not lbl.visible:
			continue
		var r := Rect2(lbl.position, lbl.size)
		var pad: float = 2.0 * float(hud.k)
		var down := bool(f.get("under", false))   # issue 4054 A7: a pinned section loss stacks down, away from the plate
		for _pass in 4:
			var moved := false
			for other: Rect2 in placed:
				if r.intersects(other):
					r.position.y = (other.end.y + pad) if down else (other.position.y - r.size.y - pad)
					moved = true
			if not moved:
				break
		lbl.position = r.position
		placed.append(r)
	if bot and not busy and not thinking and not warming and not _threat_busy and not ended and api.phase == "player" and Engine.get_process_frames() % 2 == 0:
		bot_t += dt
		if bot_t > 0.05:
			bot_t = 0.0
			var live_us := _live_cpu_start()
			_bot_step()
			_live_cpu_end(live_us, "bot_dispatch", sel)
	if args.has("trace-bot") and Engine.get_process_frames() % 120 == 0 and api != null:
		var act := ""
		for u in V.get("units", []):
			if u["active"]:
				act = "%s(%s %s)" % [u["id"], u["side"], u.get("tpl", "")]
		print("[trace] round %s phase %s side %s busy %s warming %s threat %s ended %s active %s sel %s last %.1f" % [str(V.get("round")), str(api.phase), str(V.get("side")), str(busy), str(warming), str(_threat_busy), str(ended), act, sel, Time.get_ticks_msec() / 1000.0 - last_progress])
	if args.has("quit-after") and Time.get_ticks_msec() / 1000.0 - t_start > float(args["quit-after"]):
		_quit_report()


# Issue 5392 (Wave A, Tech #5): diegetic cues (shield shatter VFX/SFX and hull fire VFX/SFX) already read cleanly,
# so compact mode drops these redundant prose labels while preserving numeric damage, critical indicators and hit odds.
const COMPACT_DIEGETIC_PROSE: Array[String] = ["Shields down", "Fire on deck"]

# Issue 4407 + 5392: what a callout still says under the player's Floating Combat Text choice, "" for nothing. "compact"
# drops redundant diegetic prose ("Shields down", "Fire on deck") while keeping numeric damage, criticals and section losses;
# "numbers" keeps only the change itself ("Critical -31 hull" is "-31 hull") and "off" draws none. The battle log keeps its
# own full line for every one of them.
static func float_words(choice: String, text: String) -> String:
	if choice == "off":
		return ""
	if choice == "compact":
		var kept := PackedStringArray()
		for line in text.split("\n"):
			if line.strip_edges() in COMPACT_DIEGETIC_PROSE:
				continue
			kept.append(line)
		return "\n".join(kept)
	if choice != "numbers":
		return text
	for line in text.split("\n"):
		for i in line.length() - 1:
			if line[i] in ["−", "-", "+"] and line[i + 1].is_valid_int():
				var change := line.substr(i)
				return "" if change.contains("%") else change   # an odds or damage bonus is no change to a ship
	return ""


# Callouts that repeat what the player just saw or ordered. The shot flies wide and the log names the miss and the brace.
const FLOAT_CLUTTER: Array[String] = ["Miss", "Near miss", "Braced"]


func _float(id, text: String, col: Color, dy := 0.0) -> void:
	var shield_break := text.begins_with("Shields down")
	text = float_words(_ov.float_text_mode, text)
	if text == "" or not views.has(id):
		return
	_float_at(_pos(id), text, col, dy)
	floats[-1]["id"] = str(id)
	if hud is HUD and (_side(id) == "player" or shield_break):
		hud.style_float(floats[-1]["lbl"], text, col, _side(id) == "player", shield_break)   # issue 4302 + 5392: player styling and compact shield-break styling


static func _is_zero_damage_float(text: String) -> bool:
	var t := text.strip_edges()
	if t.contains(": "):
		t = t.substr(t.find(": ") + 2).strip_edges()
	if not (t.begins_with("−") or t.begins_with("-")):
		return false
	var num := t.trim_prefix("−").trim_prefix("-").get_slice(" ", 0)
	return num.is_valid_float() and absf(num.to_float()) < 0.005


# A rules.gd flt() callout. Issue 4054 A7: a section loss ("Engines destroyed") stays pinned just under the struck ship's
# own plate and never rises toward a neighbour, and an enemy's loss takes the foe ring colour (FOE_RING, R575: red is the
# Hunter's), so it never reads as a hit on one of your ships. Not HUD.FOE: the float's col_of maps that name tint to ivory.
func _rules_float(unit, text: String, col_s: String, dy: float) -> void:
	if text in FLOAT_CLUTTER or _is_zero_damage_float(text) or float_words(_ov.float_text_mode, text) == "":
		return
	var id := str(unit) if unit != null else ""
	var cat := _legacy_float_category(text)
	if cat != "" and id != "":
		var ckey := "%s|%s" % [id, cat]
		if _batch_callout_seen.has(ckey):
			return
		_batch_callout_seen[ckey] = true
	if id != "" and views.has(id) and text.ends_with(" destroyed"):
		_float(id, text, HUD.FOE_RING if _side(id) == "enemy" else Color(col_s), 0.0)
		floats[-1]["under"] = true
		floats[-1]["end"] = 2.2
		return
	_float(unit, text, Color(col_s), dy)


func _float_at(pos: Vector3, text: String, col: Color, dy := 0.0) -> void:
	var lbl: Label = hud.make_float(text, col)
	floats.append({"lbl": lbl, "pos": pos, "t": 0.0, "dy": dy * hud.k})


# Walk picks in commit order. An unassigned gun would fire after every planned attack.
func _prior_guns(id: String, tid: String, first: int) -> Dictionary:
	var prior := {"guns": [], "fold_spent": false}
	if id == sel:
		for pick in aims:
			for i in pick["guns"]:
				if pick["tid"] == tid:
					if i == first: return prior
					prior.fold_spent = true
				prior.guns.append(i)
	return prior

# Presentation queries after _api_join. Each gun tooltip estimates that gun alone.
func _volley_preview(id: String, guns: Array, tid: String, st = null, sec := "") -> Dictionary:
	if guns.is_empty(): return {}
	var u = api.unit(id)
	var source = u if st == null else _R().stateView(u, st)
	var prior := _prior_guns(id, tid, guns[0])
	return _R().previewVolley(source, guns, api.unit(tid), sec if sec != "" else null, prior.guns, prior.fold_spent)


func _fire_preview(id: String, wi: int, tid: String) -> Dictionary:
	return _volley_preview(id, [wi], tid, null, _aim_sec(tid))[wi]


# A rejected shot has a reason and no odds. Only a legal gun can be excluded from a volley.
func _fire_preview_at(id: String, wi: int, tid: String, st: Dictionary) -> Dictionary:
	var u = api.unit(id)
	var t = api.unit(tid)
	if u == null or t == null or wi < 0 or wi >= u["weapons"].size(): return {}
	var source = _R().stateView(u, st)
	if _R().braceBlocksFire(source):
		return {"reject": "braced"}
	if id == sel:
		for aim in aims:
			if aim["tid"] != tid and wi in aim["guns"]:
				return {"reject": "aimed elsewhere"}
	if not _R().canFire(source, u["weapons"][wi], t):
		var reject := str(api.preview_fire_at(id, wi, tid, st).get("reject", ""))
		if reject == "":
			reject = "wings only" if u["weapons"][wi]["k"] == "flak" else "can't fire from the marked hex"
		return {"reject": reject}
	if id == sel and (_aimed(tid) or (atk != null and target == tid)) and wi not in _shown_set(tid):
		return {"reject": "excluded"}
	var preview: Dictionary = _volley_preview(id, [wi], tid, st, _aim_sec(tid))[wi]
	preview["bears"] = true
	return preview


# ---------------------------------------------------------------- #271 Glass Shell: what the new HUD blocks read
# All read from the rules' own state (no numbers made up in the HUD); each keeps its last answer while the enemy's step
# or the threat map holds the rules on another thread. Issue 4093: the reads themselves are the pure read model in
# ui/battle/hud_model.gd; what stays here gathers its inputs (selection, aims, plan, the drawn bars) and keeps the caches.

var _crests := {}
var _info_last := {}
var _hunter_last := {}


func _fac_crest(fac: String) -> Texture2D:
	if fac == "":
		return null
	if not _crests.has(fac):
		_crests[fac] = load("res://portraits/portraits.gd").faction_crest(fac)
	return _crests[fac]


# the top bar: the enemy's faction (its plain name), its ships, the run's Heat level (issue 4093: hud_model.gd battle_info)
func _battle_info() -> Dictionary:
	if api == null or not _api_join():
		return _info_last
	_info_last = HudModel.battle_info(_R(), V.get("units", []), TBL, _enemy_fac())
	_info_last["strength"] = _enemy_strength()
	return _info_last


# Issue 4302 (A8): the enemy fleet's strength for the objective's bar: what it brought, what is left, and the strength at
# which it breaks (rules.gd checkEndRules, 35%). Empty when breaking the fleet does not win this battle.
func _enemy_strength() -> Dictionary:
	var start := int(V.get("enemy_start_cp", 0))
	var o = V.get("obj")
	var kind := str(o.get("type")) if o is Dictionary else "rout"
	if start <= 0 or boss_fight or _jt(V.get("no_rout")) or kind not in ["rout", "ambush", "break", "hold"]:
		return {}
	return {"now": int(V.get("enemy_cp", 0)), "start": start, "breaks": floori(start * 0.35)}


# the Hunter block: who leads the enemy, aboard what, when he runs, what he adapted to and the weaknesses you found
# (issue 4093: hud_model.gd hunter_info)
func _hunter_info() -> Dictionary:
	if api == null or not _api_join():
		return _hunter_last
	# issue 4093: the Hunter's crest is loaded (and cached in _crests) here, only when this battle has a Hunter, and
	# handed to the read model as a plain value, so the model never calls back into the battle
	var r = _R()
	var N = HudModel.active_hunter(r)
	var crest: Texture2D = _fac_crest(str(N.get("fac", ""))) if N is Dictionary else null
	_hunter_last = HudModel.hunter_info(r, TBL, crest)
	return _hunter_last


# Issue 4799: the boss warning pill, for the ship that is up. The rules are already past a batch that waits or still plays, so until
# it ends, or while a worker owns the rules, the pill keeps its last facts. Only the warning itself changes it on the way.
var _watch_last := {}
var _plan_last := {}
var _watch_hold := false


func _plan_info(warned := false) -> Dictionary:
	if (warned or (batches.is_empty() and not _watch_hold)) and api != null and _api_join():
		_plan_last = HUD.BattlePlanCard.spec_for(_R(), sel)
	return _plan_last


func _watch_info(warned := false) -> Dictionary:
	if (warned or (batches.is_empty() and not _watch_hold)) and api != null and _api_join():
		_watch_last = ThreatWatch.read(_R(), sel)
	return _watch_last


func _hud_unpin_target() -> void:
	if is_instance_valid(hud) and hud.has_method("unpin_target"):
		hud.unpin_target()
	_sync_target_silhouette()


func _hud_clear_hover_ship() -> void:
	if is_instance_valid(hud) and hud.has_method("clear_hover_ship"):
		hud.clear_hover_ship()


func _hud_is_target_pinned() -> bool:
	return is_instance_valid(hud) and hud.has_method("is_target_pinned") and hud.is_target_pinned()


func _hud_pinned_target_id() -> String:
	return str(hud.pinned_target_id()) if is_instance_valid(hud) and hud.has_method("pinned_target_id") else ""


func _hud_pin_target(info: Dictionary, anchor: Vector2, ship_box := Rect2()) -> void:
	if is_instance_valid(hud) and hud.has_method("pin_target"):
		hud.pin_target(info, anchor, ship_box)
	_sync_target_silhouette()


func _hud_set_hover_ship(info: Dictionary, anchor: Vector2, ship_box := Rect2()) -> void:
	if is_instance_valid(hud) and hud.has_method("set_hover_ship"):
		hud.set_hover_ship(info, anchor, ship_box)


func _ship_keepout_box(uid: String) -> Rect2:
	if uid == "" or not views.has(uid) or not is_instance_valid(views[uid]) or cam == null or not is_inside_tree():
		return Rect2()
	var vs := get_viewport().get_visible_rect().size
	var sv: ShipView = views[uid]
	var hull_r := _ship_hull_box(sv, vs)
	var tgt_r := _ship_target_box(sv, vs)
	if hull_r.has_area() and tgt_r.has_area():
		return hull_r.merge(tgt_r)
	return tgt_r if tgt_r.has_area() else hull_r


func _ship_screen_pos(uid: String) -> Vector2:
	if uid == "" or not views.has(uid) or not is_instance_valid(views[uid]) or cam == null:
		return Vector2.ZERO
	var sv: ShipView = views[uid]
	var pos_3d := sv.visual_position()
	if cam.is_position_behind(pos_3d):
		return Vector2.ZERO
	return cam.unproject_position(pos_3d)


func _hover_ship_info(uid: String) -> Dictionary:
	if uid == "" or not VU.has(uid) or VU[uid]["dead"] or not _api_join():
		return {}
	var verb := _click_verb(uid)
	if mode != "" or wing_sel != "":
		return {"id": uid, "verb": verb} if verb != "" else {}
	if uid == _pinned_uid:
		return {"id": uid, "verb": verb}
	var u: Dictionary = VU[uid]
	var d: Dictionary = disp.get(uid, {"hp": u["hp"], "sh": u["sh"], "shp": _z0(u.get("shp"))})
	var best_hit := -1
	var no_shot := ""
	if u["side"] == "enemy" and sel != "" and VU.has(sel) and VU[sel]["side"] == "player" and api.phase == "player":
		var set: Array = _shown_set(uid)
		best_hit = HudModel.best_hit(set, _volley_preview(sel, set, uid, _shot_state(uid), _aim_sec(uid)))
		if best_hit < 0:
			no_shot = HudModel.no_shot_tag(_cant_fire_reason(uid))
	return HudModel.hover_info(uid, u, d, best_hit, no_shot, verb)


# Issue 3999 (R177): what a click on this ship does now, in one word or two, from the same branches as _on_click: the
# hover readout says it. "" when a click does nothing.
func _click_verb(uid: String) -> String:
	if not VU.has(uid) or not _can_act():
		return ""
	var u: Dictionary = VU[uid]
	var s := _sel_unit()
	# Only offered targets get a special order. Hex abilities use their own forecast.
	if mode == "ram":
		var ram = _ui(sel).get("ram") if _usable(s) else null
		return "Ram" if ram is Dictionary and str(ram.target) == uid else ""
	if mode != "":
		return ""
	if wing_sel != "":
		if u["side"] == "enemy":
			return "Strike"
		return "Guard" if uid != wing_sel and u["side"] == "player" and not u.get("squadron", false) else ""
	if u["side"] == "enemy":
		if _pinned_uid == uid:
			return "Fire" if _fire_ready(uid) else "Unpin"
		if _fire_ready(uid):
			return "Reopen"
		if not _usable(s):
			return "Pin"
		if not _firing_set(uid).is_empty():
			return "Aim"
		if aims.is_empty() and int(s.get("moveLeft", 0)) > 0 and _attack_move(uid) != null:
			return "Burn and aim"
		return "Pin"
	if u["side"] != "player":
		return ""
	if bool(u.get("squadron", false)):
		return "Select wing" if api.has_method("wing_order") else ""
	if uid == sel:
		if plan != null and plan_k == board.key(int(u["q"]), int(u["r"])):
			return "Confirm"
		return "Clear plan" if (plan != null or target != "" or not aims.is_empty()) else ""
	var act := _active_id()
	if (act != "" and act != uid) or not _usable(u):
		return "Unpin" if _pinned_uid == uid else "Pin"
	return "Select"


func _ship_card_info(uid: String) -> Dictionary:
	if uid == "" or not VU.has(uid) or VU[uid]["dead"] or not _api_join():
		return {}
	if VU[uid]["side"] == "enemy":
		return _target_info(uid)
	var u: Dictionary = VU[uid]
	var ru = api.unit(uid)
	if ru == null:
		return {}
	var d: Dictionary = disp.get(uid, {"hp": u["hp"], "sh": u["sh"], "shp": _z0(u.get("shp"))})
	var view: ShipView = views.get(uid)
	var parts: Array[Dictionary] = _plate_state[uid]["sections"] if _plate_state.has(uid) else ShipSections.read(u)
	return HudModel.ship_card_info(uid, u, ru, d, view.code if is_instance_valid(view) else "", parts, TBL, _R())


# The enemy aimed at (or under the pointer, or explicitly pinned) and what the bearing guns are expected to take from its
# shield pool and hull. Issue 4093: hud_model.gd target_info builds the card; this gathers what it reads.
func _target_info(tid_override := "") -> Dictionary:
	if api == null or api.phase != "player" or ended or bot or showcase or sel == "" or not VU.has(sel) or VU[sel]["side"] != "player":
		return {}
	var tid := tid_override if tid_override != "" else target
	if tid == "":
		var hu := _unit_at(hover.x, hover.y)
		if not hu.is_empty() and hu["side"] == "enemy":
			tid = str(hu["id"])
	if tid == "" or not VU.has(tid) or VU[tid]["dead"] or not _api_join():
		return {}
	var tu: Dictionary = VU[tid]
	var ru = api.unit(sel)
	var foe = api.unit(tid)
	if ru == null or foe == null: return {}
	var view: ShipView = views.get(tid)
	var set: Array = _shown_set(tid)
	var shot = _shot_state(tid)
	var blocked := {}
	if set.is_empty():
		# main's wording (issue 3111): blockers read from the planned hex too
		var blockers := _shot_blockers(tu)
		blocked = {"any": not blockers.is_empty(), "reason": _forecast_blocker(tid, blockers), "text": _blocker_text(tu, blockers)}
	return HudModel.target_info(_R(), TBL, {
		"id": tid, "su": VU[sel], "u": tu, "ru": ru, "foe": foe, "d": disp.get(tid, {"hp": tu["hp"], "sh": tu["sh"]}),
		"code": view.code if is_instance_valid(view) else "", "guns": set, "shot": shot,
		"volley": _volley_preview(sel, set, tid, shot, _aim_sec(tid)), "armed": armed, "aimed": _aimed_guns(),
		"planned": plan != null, "burn_line": _burn_summary() if atk != null and target == tid else "", "blocked": blocked,
		"parts": _plate_state[tid]["sections"] if _plate_state.has(tid) else ShipSections.read(tu), "fire": _fire_cta(tid),
		"burning": atk != null, "called": _called_info(tid)})


# every gun index aimed at any target (the read model's "aimed": _gun_aimed asks the same of one gun)
func _aimed_guns() -> Array:
	var out: Array = []
	for a in aims:
		out.append_array(a["guns"] as Array)
	return out


# Issue 2033: what the target bar's priority pick shows (hud_model.gd called_info). Empty when the target is not aimed.
func _called_info(tid: String) -> Dictionary:
	if not _aimed(tid) or not _api_join():
		return {}
	return HudModel.called_info(_R(), api.unit(tid), _aim_sec(tid))


func _float_hit(id, sh: float, hull: float, crit) -> void:
	if int(sh) > 0:
		_float(id, "−%d shield" % int(sh), Color("#92b8e8"), FLOAT_LANE_SHIELD)
	if int(hull) > 0:
		_float(id, ("Critical −%d hull" if crit else "−%d hull") % int(hull), Color("#ffd27a") if crit else Color("#ffad3b"), 0)
	elif crit:
		_float(id, "Critical", Color("#ffb23e"), FLOAT_LANE_SHIELD * 2.0)


# ---------------------------------------------------------------- onboarding (ui3d.js tutorialCheck)

func _tip_log(kind: String, id: String, why := "") -> void:
	plog.teaching(kind, id, int(V.get("round", 0)), tip_slot, why)


func _tip_retire(id: String, why: String) -> void:
	if bot or showcase or tips.has(id): return
	tips[id] = true
	if tip_pending == id: tip_pending = ""
	if _tip_hesitation_id == id or tip_pulse_id == id: _tip_clear_hesitation()
	_tip_log("retire", id, why)
	if tip_current == id:   # issue 4554: the player just did what the card on screen teaches, so it goes and the next can come
		_tip_dismiss(why)
	else:
		_save_opts()


# Council item 18 (issue 1403): an action card the player has not seen yet is not retired by the action it teaches. "Taking
# turns" is earned by the first shot and shows on the next hand-over, so End ship, Tab or a ship ending itself in between
# used to retire it unseen. It retires only once it is on screen or was dismissed in this battle.
func _tip_retire_seen(id: String, why: String) -> void:
	if tip_current == id or tip_dismissed.has(id):
		_tip_retire(id, why)


func _tip_dismiss(why: String) -> void:
	if tip_current == "": return
	var id := tip_current
	_tip_log("dismiss", id, why)
	tip_dismissed[id] = true
	if why == "got_it" and id not in Teaching.ACTION_IDS: tips[id] = true
	tip_current = ""
	hud.hide_tipcard()
	_save_opts()


func _tip_turn_passed() -> void:
	if tip_current != "" and tip_slot != tip_card_slot: tip_card_old = true


# Only completed rules events count, never a click, a preview, or a rejected command.
func _tip_completed(e: Dictionary) -> void:
	var kind := str(e.get("t", ""))
	if kind == "activation":
		tip_slot = "%s:%s:%s" % [str(V.get("round", 1)), str(e.get("side", "")), str(e.get("unit", ""))]
		_tip_turn_passed()
	# issue 4042 (audit 3878): the player's Command names no unit; giving it retires the Command card in the saved tips,
	# so a later battle never teaches a Command the player has already used
	if kind == "command" and e.get("side") == "player":
		_tip_retire("resolve", "command")
		return
	var id := str(e.get("unit", ""))
	if _side(id) != "player" or _is_wing(id): return
	if kind == "move" or (kind == "order" and e.get("order") == "brace"):
		_tip_retire("select", kind)
	if kind == "fire":
		tip_shot = true
		_tip_retire("target", "shot_resolved")
	if kind in ["ram"]: _tip_retire("close", kind)


static func _tip_real_dt(dt: float) -> float:
	return clampf(dt / maxf(Engine.time_scale, 0.001), 0.0, 0.1)


func _tip_hesitation_on() -> bool:
	return tip_hesitation_delay > 0.0 and (tip_hesitation_active or (DisplayServer.get_name() != "headless" and is_inside_tree() and is_processing()))


func _tip_needs_hesitation(id: String) -> bool:
	return id in TIP_HESITATION_IDS and _tip_hesitation_on()


func _tip_reach_color() -> Color:
	if tip_pulse_id != "select" or tip_pulse_strength <= 0.0:
		return REACH_C
	var c := REACH_C.lerp(REACH_HOT, 0.42 * tip_pulse_strength)
	c.a = minf(0.46, REACH_C.a + 0.16 * tip_pulse_strength)
	return c


func _tip_target_fill_color() -> Color:
	if tip_pulse_id != "target" or tip_pulse_strength <= 0.0:
		return Color(0.0, 0.0, 0.0, 0.0)
	return Color(TARGET_RING.r, TARGET_RING.g, TARGET_RING.b, 0.24 * tip_pulse_strength)


func _blast_key_set(marked: Array) -> Dictionary:
	var out := {}
	if board == null or not is_instance_valid(board): return out
	for h in marked:
		out[board.key(int(h.x), int(h.y))] = true
	return out


func _locked_blast_keys() -> Dictionary:
	var shot := _locked_blast()
	return _blast_key_set(_blast_hexes(int(shot.center.q), int(shot.center.r))) if not shot.is_empty() else {}


func _tip_fired_button_rect() -> Rect2:
	if not is_instance_valid(hud) or not (hud is HUD) or not is_instance_valid(hud.ledger) or not is_instance_valid(hud.root):
		return Rect2()
	var L = hud.ledger
	if not L.is_visible_in_tree() or L.modulate.a < 0.5:
		return Rect2()
	var xform: Transform2D = hud.root.get_global_transform_with_canvas().affine_inverse() * L.get_global_transform_with_canvas()
	for want_act in ["end", "next"]:
		for h in L.hits:
			if str(h.get("act", "")) == want_act and h.get("r") is Rect2:
				var r: Rect2 = h["r"]
				if r.has_area():
					return xform * r
	return Rect2()


func _hide_tip_pulse_panel() -> void:
	_tip_pulse_rect = Rect2()
	if is_instance_valid(_tip_pulse_panel):
		_tip_pulse_panel.visible = false


func _free_tip_pulse_panel() -> void:
	_tip_pulse_rect = Rect2()
	if is_instance_valid(_tip_pulse_panel):
		_tip_pulse_panel.queue_free()
	_tip_pulse_panel = null
	_tip_pulse_box = null


func _update_tip_pulse_panel() -> void:
	if tip_pulse_id != "fired" or tip_pulse_strength <= 0.0 or _cinematic_mode or not is_instance_valid(hud) or not (hud is HUD):
		_hide_tip_pulse_panel()
		return
	var r := _tip_fired_button_rect()
	if not r.has_area() or hud.root == null or not is_instance_valid(hud.root):
		_hide_tip_pulse_panel()
		return
	if not is_instance_valid(_tip_pulse_panel):
		_tip_pulse_panel = Panel.new()
		_tip_pulse_panel.name = "TipHesitationPulse"
		_tip_pulse_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_tip_pulse_box = StyleBoxFlat.new()
		_tip_pulse_box.bg_color = Color(0.0, 0.0, 0.0, 0.0)
		_tip_pulse_box.draw_center = false
		_tip_pulse_box.set_border_width_all(2)
		_tip_pulse_box.set_corner_radius_all(3)
		_tip_pulse_panel.add_theme_stylebox_override("panel", _tip_pulse_box)
		hud.root.add_child(_tip_pulse_panel)
	elif _tip_pulse_panel.get_parent() != hud.root:
		_tip_pulse_panel.reparent(hud.root, false)
	var border_w := maxi(2, int(round(2.0 * float(hud.k))))
	_tip_pulse_box.set_border_width_all(border_w)
	_tip_pulse_box.border_color = Color(1.0, 0.541, 0.227, 0.78 * tip_pulse_strength)
	var padded := r.grow(2.0)
	_tip_pulse_rect = r
	_tip_pulse_panel.position = padded.position.round()
	_tip_pulse_panel.size = padded.size.round()
	_tip_pulse_panel.visible = true


func _apply_tip_board_pulse() -> void:
	if quitting or board == null or not is_instance_valid(board) or board.fills == null or _cinematic_mode:
		_tip_pulse_hexes.clear()
		return
	var blast_keys := _locked_blast_keys()
	var blast_fill: Color = Board.LS.ROLE["blast_fill"]
	var blast_ring: Color = Board.LS.ROLE["blast"]
	var changed := false
	if tip_pulse_id != "target" or tip_pulse_strength <= 0.0:
		for ek in _tip_pulse_hexes:
			if not blast_keys.has(ek) and board.overlay.has(ek) and not (board.overlay[ek] as Color).is_equal_approx(blast_fill):
				board.overlay.erase(ek)
				changed = true
		_tip_pulse_hexes.clear()
	if not threat_on and not reach_map.is_empty():
		var want_reach := _tip_reach_color()
		for k in reach_map:
			if blast_keys.has(k): continue
			if int(board.style_over.get(k, 0)) == 1 and board.overlay.has(k):
				if not (board.overlay[k] as Color).is_equal_approx(want_reach):
					board.overlay[k] = want_reach
					changed = true
	if tip_pulse_id == "target" and tip_pulse_strength > 0.0 and not threat_on and _can_act() and _api_join():
		var want_tgt := _tip_target_fill_color()
		var next_hexes: Array[String] = []
		for tid in _red_ring_targets():
			if not VU.has(tid): continue
			var e: Dictionary = VU[tid]
			for h in e.get("foot", [e]):
				var ek: String = board.key(int(h["q"]), int(h["r"]))
				if blast_keys.has(ek): continue
				if board.ring_over.has(ek) and (board.ring_over[ek] as Color).is_equal_approx(blast_ring): continue
				if board.overlay.has(ek) and ((board.overlay[ek] as Color).is_equal_approx(blast_fill) or ek not in _tip_pulse_hexes): continue
				board.overlay[ek] = want_tgt
				next_hexes.append(ek)
				changed = true
		for old_ek in _tip_pulse_hexes:
			if old_ek not in next_hexes and not blast_keys.has(old_ek) and board.overlay.has(old_ek) and not (board.overlay[old_ek] as Color).is_equal_approx(blast_fill):
				board.overlay.erase(old_ek)
				changed = true
		_tip_pulse_hexes = next_hexes
	if changed:
		board.refresh()


func _tip_reset_pulse(restore_board := true) -> void:
	var had_pulse := tip_pulse_id != "" or tip_pulse_strength > 0.0 or not _tip_pulse_hexes.is_empty()
	tip_pulse_id = ""
	tip_pulse_strength = 0.0
	_tip_pulse_quant = -1
	_hide_tip_pulse_panel()
	if had_pulse and restore_board:
		_apply_tip_board_pulse()


func _tip_clear_hesitation(restore_board := true) -> void:
	tip_hesitation_t = 0.0
	_tip_hesitation_id = ""
	_tip_hesitation_slot = ""
	_tip_reset_pulse(restore_board)


func _tip_note_player_action() -> void:
	if _tip_hesitation_id == "" and tip_pulse_id == "":
		return
	tip_hesitation_t = 0.0
	_tip_reset_pulse(true)


func _step_tip_hesitation(dt: float) -> void:
	var can_tick: bool = not tips_off and not bot and not showcase and not ended and not _cinematic_mode \
		and tip_handed and not busy and not warming and not opening and not thinking \
		and api != null and str(api.phase) == "player" \
		and tip_pending in TIP_HESITATION_IDS and _tip_needs_hesitation(tip_pending) \
		and (hud == null or hud.tipcard == null or tip_card_old) \
		and not _battle_modal_open() \
		and tip_slot != "" and not tip_shown_slots.has(tip_slot)
	if not can_tick:
		_tip_reset_pulse(true)
		return
	if _tip_hesitation_id != tip_pending or _tip_hesitation_slot != tip_slot:
		_tip_clear_hesitation()
		_tip_hesitation_id = tip_pending
		_tip_hesitation_slot = tip_slot
	tip_hesitation_t += maxf(dt, 0.0)
	if tip_hesitation_t >= tip_hesitation_delay:
		_tutorial()
		return
	if tip_hesitation_t >= tip_hesitation_pulse_at:
		var prev_id := tip_pulse_id
		tip_pulse_id = tip_pending
		var elapsed := tip_hesitation_t - tip_hesitation_pulse_at
		tip_pulse_strength = TIP_PULSE_CALM if (reduce_motion or reduce_flashing) else (0.25 + 0.75 * (0.5 - 0.5 * cos(elapsed * TAU * TIP_PULSE_HZ)))
		var q := int(round(tip_pulse_strength * 20.0))
		if tip_pulse_id == "fired":
			if prev_id != tip_pulse_id or q != _tip_pulse_quant:
				_tip_pulse_quant = q
				_apply_tip_board_pulse()
				_update_tip_pulse_panel()
			elif not is_instance_valid(_tip_pulse_panel) or not _tip_pulse_panel.visible or _tip_fired_button_rect() != _tip_pulse_rect:
				_update_tip_pulse_panel()
		elif prev_id != tip_pulse_id or q != _tip_pulse_quant:
			_tip_pulse_quant = q
			_hide_tip_pulse_panel()
			_apply_tip_board_pulse()
	else:
		_tip_reset_pulse(true)


func _tutorial() -> void:
	if tips_off or bot or showcase or ended or not tip_handed or (hud.tipcard != null and not tip_card_old) or V.is_empty() or not _api_join(): return
	var info: Dictionary = api.teaching_info()
	var battle_n := int(info.get("battle", 1))
	var targets := _red_ring_guns() > 0
	if tip_pending == "target" and not targets: tip_pending = ""
	var close := false
	if sel != "" and not _sel_unit().is_empty():
		var cu := _ui(sel)
		close = cu.get("ram") != null
	var ev = info.get("event")
	var round_n := int(V["round"])
	var warn: bool = ev is Dictionary and ev.get("k") in ["reinf_enemy", "reinf_ally"] and not ev.get("done", false) and int(ev.get("warnR", round_n + 1)) <= round_n and round_n < int(ev.get("r", 0)) and not info.get("arrived", false)
	if tip_pending == "reinforce_warn" and not warn: tip_pending = ""
	var command_ready: bool = api.has_method("can_command") and api.can_command()
	if tip_pending == "resolve" and not command_ready: tip_pending = ""   # issue 4042: a spent or unready Command waits no more
	var cond := {"select": tip_handed, "target": targets, "fired": tip_shot, "move": tip_enemy_done,
		"threat": battle_n >= 2 and int(V["round"]) >= 2, "reinforce_warn": battle_n >= 2 and warn, "close": battle_n >= 2 and close,
		# issue 4042: Command is taught the first time it is ready, from Battle 2 on (after the objective card); using it first
		# retires the card for good (_tip_completed), so it never teaches what the player already did
		"resolve": battle_n >= 2 and command_ready,
		"objective": battle_n >= 2 and V.get("obj") != null and str(V["obj"].get("type", "rout")) not in ["rout", "ambush"],
		"flagship": boss_fight}
	var cards := [TIP_FLAGSHIP] + TIPS
	var hesitate_mode := _tip_hesitation_on()
	# Hazard and rule cards take priority immediately over a self-evident tip that is only waiting on hesitation.
	if hesitate_mode and tip_pending in TIP_HESITATION_IDS and tip_hesitation_t < tip_hesitation_delay:
		for t in cards:
			var tid := str(t[0])
			if tid in TIP_HESITATION_IDS: continue
			if not tips.has(tid) and not tip_dismissed.has(tid) and tid != tip_current and cond.get(tid, false):
				_tip_clear_hesitation()
				tip_pending = tid
				break
	# One waiting condition only. It keeps its place until the next available activation.
	if tip_pending == "":
		if hesitate_mode:
			for pass_i in 2:
				for t in cards:
					var tid := str(t[0])
					if (tid in TIP_HESITATION_IDS) != (pass_i == 1): continue
					if not tips.has(tid) and not tip_dismissed.has(tid) and tid != tip_current and cond.get(tid, false):
						tip_pending = tid
						break
				if tip_pending != "": break
		else:
			for t in cards:
				if not tips.has(t[0]) and not tip_dismissed.has(t[0]) and t[0] != tip_current and cond.get(t[0], false):
					tip_pending = t[0]
					break
	if tip_pending == "" or busy or warming or opening or tip_slot == "" or tip_shown_slots.has(tip_slot):
		if tip_pending == "" or tip_pending not in TIP_HESITATION_IDS:
			_tip_clear_hesitation()
		return
	if _tip_needs_hesitation(tip_pending):
		if tip_card_old and tip_current != "":
			_tip_dismiss("next_card")
			tip_card_old = false
		if _tip_hesitation_id != tip_pending or _tip_hesitation_slot != tip_slot:
			_tip_clear_hesitation()
			_tip_hesitation_id = tip_pending
			_tip_hesitation_slot = tip_slot
		if tip_hesitation_t < tip_hesitation_delay:
			return
	for t in cards:
		if t[0] == tip_pending:
			_tip_clear_hesitation()
			_tip_dismiss("next_card")   # one nobody clicked away; it was not learned, so a later battle shows it again
			tip_current = tip_pending
			tip_pending = ""
			tip_shown_slots[tip_slot] = true
			tip_card_slot = tip_slot
			tip_card_old = false
			hud.show_tipcard(t[0], _tip_title(t), _tip_body(t))
			_tip_log("show", t[0])
			return


func _tip_title(t: Array) -> String:
	var own := _no_shield_card()
	return str(own[0]) if t[0] == "move" and not own.is_empty() else str(t[1])


# The Chorus and Eclipse card in place of the shield bar's, or [] for a fleet with a shield anywhere in it (one captured
# Eclipse hull leading a Crusade fleet is no Eclipse fleet).
func _no_shield_card() -> Array:
	if V.get("units", []).any(func(u): return u.get("side") == "player" and float(_z0(u.get("shMax"))) > 0.0):
		return []
	return TIP_NO_SHIELDS.get(_player_fac(), [])


# Issue 4042: the card text the player reads. "select" drops its Brace clause for a fleet whose faction cannot Brace;
# "resolve" names the real Command button ("Fire for effect [C]"), as the button itself reads.
func _tip_body(t: Array) -> String:
	var id := str(t[0])
	match id:
		"select":
			var k_tl := KeyBindings.key_label(&"vs_turn_left")
			var k_tr := KeyBindings.key_label(&"vs_turn_right")
			var k_confirm := KeyBindings.confirm_keys()
			if _jt(TBL.get("FAC_GATES", {}).get(_player_fac(), {}).get("noBrace")):
				return "Click a blue hex to plan your move, %s or %s to turn, and %s to confirm. Moving 2 or more hexes makes you much harder to hit." % [k_tl, k_tr, k_confirm]
			return "Click a blue hex to plan your move, %s or %s to turn, and %s to confirm. Moving 3 or more hexes makes you harder to hit, and Brace trades firing for less hull damage." % [k_tl, k_tr, k_confirm]
		"target":
			return "Click an enemy on a red hex to aim, then click it again or press %s to fire. Keys %s arm one gun, and Esc clears the plan." % [KeyBindings.confirm_keys(), KeyBindings.weapon_keys_plain()]
		"fired":
			return "Sides alternate one ship at a time until every ship has acted. Press %s to end this ship early, or %s for the next ship." % [KeyBindings.end_ship_keys(), KeyBindings.key_label(&"vs_next_ship")]
		"move":
			var own := _no_shield_card()
			if not own.is_empty():
				return str(own[1])
		"threat":
			return "Press %s to see enemy fire next turn. Darker hexes take more fire." % KeyBindings.key_label(&"vs_threat_map")
		"close":
			return "Press %s to ram an enemy dead ahead. Check the recoil before committing." % KeyBindings.key_label(&"vs_ram")
		"resolve":
			var label := _command_label()
			if label != "" and label != "Command":
				return "Hover over %s [%s] to see its effect and what waiting adds. Press twice to give the order." % [label, KeyBindings.key_label(&"vs_command")]
	return str(t[2])


func _player_fac() -> String:
	for u in V.get("units", []):
		if u.get("side") == "player":
			return str(u.get("fac", ""))
	return ""


func _load_opts() -> void:
	var o := Teaching.load_opts()
	tips = o["tips"]
	var sp = o.get("speed", 1.0)
	user_speed = float(sp) if (sp is int or sp is float) and is_finite(float(sp)) and float(sp) > 0.0 else 1.0
	Teaching.save_opts({})
	_sync_teaching_switch()
	_ov = Teaching.load_overlays()
	_apply_overlays()


# ---------------------------------------------------------------- issue 4407: overlay switches and Cinematic view

# One switch or choice from battle Settings: kept for the next battle, and drawn at once.
func _set_overlay(value, key: String) -> void:
	_ov[key] = value
	Teaching.save_opts({key: value})
	_apply_overlays()


# The board, the plates and the ship marks as the saved switches ask, or all of them off in Cinematic view. Ship marks and
# callouts read the switches where they are drawn (_board_marks, float_words).
func _apply_overlays() -> void:
	var on := not _cinematic_mode
	_relay_seat.clear()   # the RELAY name goes and comes back with its layer, so it finds its place again next frame
	if is_instance_valid(board) and board.has_method("set_overlay_layers"):
		board.set_overlay_layers(on and _ov.ov_zones, on and _ov.ov_terrain, on and _ov.ov_grid, on)
	if is_instance_valid(hud) and hud.has_method("show_ship_plates"):
		hud.show_ship_plates(_ov.ov_plates)


# U: the battle with nothing drawn over it, and back. The switches, the plan and the aims are untouched: leaving draws them
# again from where they stand, then plays any order that was waiting for the threat worker (its ship and round checked again).
# A pointer at rest on the board lights its hex or ship again, unless the result is coming (relight off).
func _set_cinematic(on: bool, relight := true) -> void:
	if on == _cinematic_mode or not is_instance_valid(hud):
		return
	_cinematic_mode = on
	if on:
		_clear_rev_buffer()
	_clear_board_hover()
	hud.set_cinematic_mode(on)
	_apply_overlays()
	if on:
		_hide_tip_pulse_panel()
		for sv in views.values():
			if is_instance_valid(sv):
				sv.set_selected(false)
				sv.set_hot(false)
		_overlay()
		_sync_target_silhouette()
		_cinematic_note()
	else:
		hud.toast("")
		_refresh_ui()
		if relight and _ptr_pos.x >= 0.0 and _ptr_pos.y >= 0.0 and not hud.over_ui(_ptr_pos):
			_on_hover(_ptr_pos)
		if not _threat_inputs.is_empty():
			_replay_threat_inputs.call_deferred(_gen)   # deferred: a prompt or the result that ends the view comes first


func _cinematic_note() -> void:
	hud.toast("Cinematic view on (%s to restore)" % KeyBindings.key_label(&"vs_cinematic_mode"))


func _sync_teaching_switch() -> void:
	tips_off = Teaching.is_off()
	if showcase or shots_dir != "" or args.has("sheet-check") or args.has("no-tips") or args.has("shots") or args.has("breach-shots") or args.has("f1-trace") or args.has("ui-shots") or args.has("tree-shots"):
		tips_off = true


func _set_teaching_off(off: bool) -> void:
	# Persist the shared switch before notifying listeners that can immediately read it back.
	Teaching.set_off(off)
	_sync_teaching_switch()
	if tips_off:
		_tip_clear_hesitation()
		_tip_dismiss("off")
	option_changed.emit("tips", not off)
	if hud != null: _refresh_ui()   # issue 3370 run 5: the deck's how-to prompt follows the switch at once


func _save_opts() -> void:
	Teaching.save_opts({"tips": tips, "speed": user_speed})


# ---------------------------------------------------------------- the bot and the screenshot jobs (battle_capture.gd)
# Issue 4093: the bot (both sides on AI, for test runs) and the screenshot jobs (--shots, --breach-shots, --move-frames,
# --planet-shot, --sheet-check, --tree-shots) live in scenes/battle/battle_capture.gd, loaded the first time one of them
# runs (_capture), so a battle a person plays never loads it. Their state stays here, where the battle stage's
# reset_encounter puts it back, and so do the entry points checks override or call (_bot_step, _snap, _quit_report).
const CAPTURE_GD := "res://scenes/battle/battle_capture.gd"
var bot_tried := {}          # ship id -> round the bot last handed it to the AI (a ship the AI leaves idle is not picked again)
var shot_n := 0
var fire_shots := 0
var _taking_shots := false
var hold := false            # --breach-shots: play holds while the camera closes in on a holed section


static func _capture() -> GDScript:
	return load(CAPTURE_GD)


# A simple player for test runs through the same commands a person uses (battle_capture.gd bot_step).
func _bot_step() -> void:
	_capture().bot_step(self)


func _snap(name: String) -> void:
	await _capture().snap(self, name)


# the enemy's share of each round in game seconds (what the player waits through at the B2 pace; hurry not pressed)
func pace_stats() -> Dictionary:
	var vals: Array = pace_enemy.values()
	if vals.is_empty():
		return {"rounds": 0}
	var tot := 0.0
	var mx := 0.0
	for v in vals:
		tot += float(v)
		mx = maxf(mx, float(v))
	var kinds := {}
	for k in pace_kind:
		if float(pace_kind[k]) >= 0.05:
			kinds[k] = snappedf(float(pace_kind[k]) / vals.size(), 0.01)
	var by_round: Array = []
	for r in pace_enemy.keys():
		by_round.append(snappedf(float(pace_enemy[r]), 0.1))
	return {"rounds": vals.size(), "enemy_s_mean": snappedf(tot / vals.size(), 0.01), "enemy_s_max": snappedf(mx, 0.01), "movement": movement, "per_round_by_kind": kinds, "by_round": by_round}


# The end of a test-run job: the battle's report, then quit (battle_capture.gd quit_report).
func _quit_report() -> void:
	_capture().quit_report(self)


# Issue 521 (carried item 4 of the issue 505 report): _quit frees the scene's children and waits two frames; a command
# still awaiting (the capture's end_activation) then resumed into _refresh_ui and _overlay on the freed HUD and board, a
# script error and then a crash on shutdown. Once quitting, neither draws.
var quitting := false


func _quit(code := 0) -> void:
	quitting = true
	if code == 0 and shots_dir != "" and PG.stop_if_any():
		code = 1
	var m = get_node_or_null("/root/Main")
	if m != null and m.has_method("quit_clean"):
		m.quit_clean(code)
		return
	set_process(false)
	for c in get_children():
		c.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	# issue 1204: every script with a GPU-holding static is on one list (render/static_caches.gd)
	load("res://render/static_caches.gd").clear_all()
	get_tree().quit(code)


# ---------------------------------------------------------------- issue 3055: the battle stage
# Neon's performance moonshot, Bet B. main.gd keeps one battle node for the session (stage_mode) and plays each later
# quick or campaign battle on it: the WorldEnvironment, lights, camera, board node, sound, the effects (their pools,
# materials, shaders, light pool and warmed stock) and the arrow and path meshes stay; everything one battle made goes.
# Leaving a battle parks the stage (hidden, switched off, its WorldEnvironment out of the tree so the title's backdrop owns
# the sky), main frees the battle's nodes in slices behind the title (stage_encounter_nodes), then reset_encounter puts
# this node's script state back as it was at the end of _ready, so no field of the last battle reaches the next one.
var stage_mode := false        # set by main before add_child; this node is the session's battle stage
var stage_parked := false
var stage_battles := 0         # battles begun on this stage (1: the first, from a fresh scene)
var _stage_snap := {}          # script variable -> its value at the end of _ready (containers deep-copied)
var _stage_kids := {}          # instance id -> true: the children _ready made, kept between battles
# What the stage keeps across reset_encounter, or what main and _begin set again for each battle. The generation counters
# never go back: a stale await from the last battle must stay stale.
const STAGE_KEEP := ["_build_gen", "_gen", "_stage_snap", "_stage_kids", "_stage_parts", "stage_mode", "stage_parked", "stage_battles",
	"made_us", "music", "softlock_s", "live_cpu_trace", "_vp_saved", "stage", "hud", "quitting",
	"_threat_tid", "_think_tid", "_kill_hold_n", "_stage_models", "_stage_rock_stock", "_stage_opening_threat",
	"_stage_world_key", "round_save_cb", "round_status_cb"]
const STAGE_MODEL_LIMIT := 12   # one recent fleet pair, without retaining the whole campaign's 4K hulls
const STAGE_PAINT_LIMIT := 256  # per model and paint pass, including different fitted scales
var _stage_models := {}        # import path -> source PackedScene and stage-local paint; no live ship nodes
var _stage_rock_stock := {}
var _stage_world_key := PackedByteArray()
var _world_key := PackedByteArray()
var _stage_opening_threat := {}   # One exact initial rules state and its derived overlay, never the rules object.
var stage_warm_skipped := false   # this battle skipped the effect warm-up (the load clock and the bench read it)
var stage_warm_delta := {}        # issue 3990: this battle warmed only these new hulls and factions (fx_stage_warm.gd plan)
var stage_warmed_new := true      # issue 3990: false only when nothing new was drawn, so the cover takes the short quiet


func stage_model_count() -> int:
	return _stage_models.size()


func _stage_model_paint(path: String) -> Variant:
	var source = _preload.get(path)
	if not source is PackedScene:
		return null
	if not _stage_models.has(path):
		if _stage_models.size() >= STAGE_MODEL_LIMIT:
			_stage_models.erase(_stage_models.keys()[0])
		_stage_models[path] = {"source": source, "base": {}, "fitted": {}, "warm": false}
	var paint: Dictionary = _stage_models[path]
	if paint["base"].size() >= STAGE_PAINT_LIMIT or paint["fitted"].size() >= STAGE_PAINT_LIMIT:
		paint["base"].clear()
		paint["fitted"].clear()
		paint["warm"] = false
	return paint


# The end of _ready on a stage: remember the clean state (no battle has begun yet: main starts it after add_child).
func _stage_snapshot() -> void:
	_stage_kids.clear()
	for c in get_children(true):
		_stage_kids[c.get_instance_id()] = true
	_stage_snap.clear()
	for p in get_property_list():
		if not (int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var n: String = p["name"]
		if n in STAGE_KEEP:
			continue
		var v = get(n)
		_stage_snap[n] = v.duplicate(true) if (v is Array or v is Dictionary) else v
	# the environment, lights and camera as _build_world left them: each battle's look (grade, SSR, fog, the world's sky,
	# a finale's dawn) changes them, and the next battle must start from the same place a fresh scene does
	_stage_parts.clear()
	for o in [env, key_light, fill_light, cam]:
		if o != null:
			_stage_parts.append([o, _stage_obj_snap(o)])


var _stage_parts: Array = []   # [object, its stored properties at the end of _ready]


static func _stage_obj_snap(o: Object) -> Dictionary:
	var d := {}
	for p in o.get_property_list():
		var u := int(p["usage"])
		if not (u & PROPERTY_USAGE_STORAGE) and not (u & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var n: String = p["name"]
		if n in ["script", "owner", "scene_file_path", "unique_name_in_owner", "current", "visible", "process_mode", "name"] or n.begins_with("metadata/"):
			continue
		var v = o.get(n)
		d[n] = v.duplicate(true) if (v is Array or v is Dictionary) else v
	return d


static func _stage_obj_restore(o: Object, d: Dictionary) -> void:
	for n in d:
		var v = d[n]
		if typeof(o.get(n)) != typeof(v) and v != null and o.get(n) != null:
			continue
		o.set(n, v.duplicate(true) if (v is Array or v is Dictionary) else v)


func _retire_audio(stop_result_sting := false) -> void:
	_audio_gen += 1
	if sfx != null:
		if stop_result_sting:
			sfx.stop_sting()
		sfx.stop_all(true)
	if death_audio != null:
		death_audio.deaths.clear()
		death_audio.serial = 0
		death_audio._death_beat_on = false
		death_audio.fx = null


# Leaving a battle on the stage: stop it, hide it and switch it off at once (no frame of it draws behind the title), and
# take its WorldEnvironment and camera out of the viewport. The nodes go next, in main's slices.
func park_stage() -> void:
	stage_parked = true
	stop_build()
	if is_in_group("battle_loading"):
		remove_from_group("battle_loading")   # Duet on PR 3079: a parked stage must not hold the world bakes' writes
	_retire()
	_drop_preload()
	if _threat_tid >= 0:
		# Its result slot and API belong to the old encounter. Reap off the leave path, as for an enemy step.
		_handed_off.append(_threat_tid)
		_detach_think(_threat_tid)
		_threat_tid = -1
		_threat_out = []
	_threat_busy = false
	_join_think()
	if gfx != null and gfx.has_method("park_encounter"):
		gfx.park_encounter()   # no new jobs, live ones retired (fx.gd), before the ships go
	_retire_audio()
	if _death_dof and cam != null:
		cam.set_close_dof(false)
	if cam != null:
		cam.current = false
	if is_instance_valid(_world_environment) and _world_environment.get_parent() == self:
		remove_child(_world_environment)   # the title's backdrop battle owns the viewport's sky while the stage is parked
	if not title_backdrop:
		LOOK.apply_roughness_limiter(false)
		if get_viewport() != null and get_viewport().scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2:
			restore_render_scale(get_viewport())   # issue 1780: the menu and map after an FSR 2.2 battle (as _exit_tree)
	visible = false
	process_mode = Node.PROCESS_MODE_DISABLED
	if is_instance_valid(hud):
		hud.hide()
	ShipView.clear_look_cache()   # the stage keeps its own paint, and clears transient copies at leave, not at the next load
	preload("res://fx/fx_hull.gd").prune_dead.call_deferred()


# Everything the last battle made, for main to free in slices: every child _ready did not make (ship views, the world,
# the ghost and previews, the arrival copies) and what the kept nodes hold for one battle (board meshes, the backdrop's
# and markers' children, the effects' wrecks and leftover effect nodes). Parents come before children.
# Issue 3055 (Neon on pc-out-3055r1: 11 leak lines at exit on every stage-on launch): a parked stage holds its
# WorldEnvironment out of the tree, so freeing the stage (the quit, or a stage dropped for other settings) does not free
# it with the children. Free it here, with its Environment, Sky and their GPU resources.
func _notification(what: int) -> void:
	if what == NOTIFICATION_UNPAUSED:
		last_progress = Time.get_ticks_msec() / 1000.0
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_PAUSED:
		_clear_rev_buffer()
		_cancel_gesture()
	if what == NOTIFICATION_PREDELETE and _world_environment != null and is_instance_valid(_world_environment) \
			and _world_environment.get_parent() == null:
		_world_environment.free()


func stage_encounter_nodes() -> Array:
	var out: Array = []
	for c in get_children(true):
		if not _stage_kids.has(c.get_instance_id()):
			out.append(c)
	for holder in [board, backdrop, marker_root]:
		if is_instance_valid(holder):
			out.append_array(holder.get_children())
	if gfx != null and gfx.has_method("encounter_nodes"):
		out.append_array(gfx.encounter_nodes())
	return out


# After the slices (or at once, before a battle that comes sooner): refill the stage as it was at the end of _ready.
# False when a kept part is gone: main makes a fresh scene.
func reset_encounter() -> bool:
	_clear_target_silhouette()
	_close_round_writer()
	cam_director.reset()
	_reset_batch_callouts()
	for n in stage_encounter_nodes():
		if is_instance_valid(n):
			MESH_RETIRE.detach(n)
			(n as Node).free()   # anything the slices have not reached yet
	if not (is_instance_valid(board) and is_instance_valid(cam) and is_instance_valid(gfx) and is_instance_valid(_world_environment)):
		return false
	if board.has_method("reset_encounter"):
		board.reset_encounter()
	fx.clear()
	gfx.reset_encounter()
	# the first-draw stager stays (what it has seen is keyed by shader and material instance, so it never skips a new
	# one); only its per-load counts start again, and keys of objects the last battle freed go (Artoo on PR 3079)
	stage.prune_freed()
	preload("res://fx/fx_hull.gd").prune_dead()
	stage.given = 0
	stage.waiting_peak = 0
	stage.late = 0
	for part in _stage_parts:
		if is_instance_valid(part[0]):
			_stage_obj_restore(part[0], part[1])
	var keep_args := args
	for n in _stage_snap:
		var v = _stage_snap[n]
		set(n, v.duplicate(true) if (v is Array or v is Dictionary) else v)
	args = keep_args   # main hands each battle its own args (main.gd _battle_node)
	retiring = false
	# what main sets per battle starts from a fresh scene's defaults (the snapshot holds the first battle's values)
	external = true
	bot = false
	in_campaign = false
	can_retreat = false
	hud.reset_encounter()
	# Audit Dec 8: a parked stage's HUD (layer 10, ledger MOUSE_FILTER_STOP) must not take the title's or map's clicks.
	if stage_parked:
		hud.hide()
	_load_opts()
	return true


# The next battle on the stage: back in the tree's drawing and processing, its WorldEnvironment and camera back.
func unpark_stage() -> void:
	stage_parked = false
	if is_instance_valid(_world_environment) and _world_environment.get_parent() == null:
		add_child(_world_environment)
		move_child(_world_environment, 0)
	visible = true
	process_mode = Node.PROCESS_MODE_INHERIT
	cam.current = true
	if not title_backdrop:
		_apply_quality(str(args.get("quality", "max")))   # the viewport's AA and shadow atlas, as _build_world set them
	if is_instance_valid(hud):
		hud.show()


# True when this stage was built for these settings: the environment, lights and effect pools follow the Graphics quality
# (and the AA settings), so a stage made at another quality is replaced by a fresh scene.
func stage_fits(a: Dictionary) -> bool:
	for k in ["quality", "cinema", "nebula_wake", "taa", "battle_aa"]:
		if str(args.get(k, "")) != str(a.get(k, "")):
			return false
	return true


# Issue 3055 item 1: battle 2 and later on the stage skip the effect warm-up when every hull of this battle was drawn
# before by these effects (the effect materials and shaders are the stage's own, so their pipelines are built; a hull is
# known by its code, faction and quality, the same file and paint). Issue 3990: one new hull or faction no longer warms
# everything again: the plan names only what is new (fx_stage_warm.gd, kept on the stage's effects), and _warmup draws
# just that (fx.gd warmup_delta). {} when this battle is not on a stage that has warmed, so it warms in full.
func _stage_warm_plan() -> Dictionary:
	if not stage_mode or stage_battles < 2 or gfx == null or not bool(gfx.get("warmed")) or args.has("stage-full-warm") \
			or not gfx.has_method("stage_warm_plan"):
		return {}
	return gfx.stage_warm_plan()
