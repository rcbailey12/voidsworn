extends RefCounted
# Issue 3063 (R554 item 3, Neon graphics moonshot section 5 item 5): the effects director. One small object on the fx
# node (fx.director) that decides, per spawn, how much of the background a busy or wide frame keeps, so the key shot
# never loses anything and a 20-ship brawl does not pay full price for effects nobody is looking at.
#
# The key shot is the latest volley's attacker and target, the line between them (the shots in flight), and every
# ship that is dying. The battle plays volleys one after another and aims at each (battle.gd _aim_on), so the latest is
# the one on show. Volleys fired on the same beat (SAME_BEAT_S, a whole fleet's salvo in a stress scene) do not each
# take the key: the pair nearest the middle of the camera's view keeps it. The previous pair stays key for HANDOVER_S,
# so its shots land as fired. Nothing near the key shot is ever thinned. Everything else is the background, and it thins by the larger of three pressures:
#   distance  from the camera, past FAR (Neon: about 140 units) to full at FAR_FULL;
#   load      volleys in flight in the last IN_FLIGHT_S, past BUSY (Neon: more than 6) to full at BUSY_FULL;
#   frame     the real wall-clock frame time (same Time.get_ticks_usec() clock scene_gate's frame_ms reads) past the
#             frame gate (RULEBOOK 3.9, 12.5 ms) to 16.7 ms.
# Load and frame pressure ease over EASE_S, and every decision is taken when an effect is born, never on one already
# drawn, so the director never makes anything pop: a spark, flipbook or puff is either born whole or not born, and a
# cavity light fades with the same eased pressure.
# At full pressure the background keeps FLOOR (Neon: about 40 percent) of its sparks, plain gas flipbooks and gas puffs,
# its cavity lights fade out, and its heat distortion ("lensing") stops; fatal hits are kept because dying ships are key.
# Kept and thinned spawns are spread evenly (an error-diffusion count per channel, no random draw), so the same battle
# thins the same way every time and fx.rng's sequence is untouched.
# Before the first volley (title scenes, galleries, checks that drive one effect) the director is idle: it keeps
# everything, as before this issue.
#
# R555 (Ryan, Dec 6 2026): the one or two biggest blasts on screen cast shadows, inside the frame gate. shadow_slots()
# says how many may (two with room under SHADOW_ROOM_MS, one under the gate, none above it); fx._update_lights claims a
# slot when a blast light first shows and keeps it for that light's life, so a shadow never switches on or off mid-blast.

const FAR := 140.0
const FAR_FULL := 200.0
const BUSY := 6.0
const BUSY_FULL := 10.0
const IN_FLIGHT_S := 2.0
const FLOOR := 0.4
const EASE_S := 0.5
const KEY_MARGIN := 6.0        # world units round a key hull (over fx.unit) that stay crisp
const LINE_MARGIN := 5.0       # and round the key line of fire
const DYING_REACH := 1.6       # a dying hull's pieces fly: this many hull lengths round it stay crisp
const HANDOVER_S := 1.0
const SAME_BEAT_S := 0.05
const DYING_HOLD_S := 9.0      # a death's story (cut, core, breakup, first wreck gas) runs about this long
const FRAME_GATE_MS := 12.5    # RULEBOOK 3.9: the measured scene gate
const FRAME_FULL_MS := 16.7
const FRAME_CAP_MS := 250.0    # cap single long hitches in the EMA; ignore >2 s pause/alt-tab gaps
const FRAME_PAUSE_MS := 2000.0
const SHADOW_ROOM_MS := 10.0
const SHADOW_MAX := 2          # R555: the one or two biggest blasts
# Neon blocker 2 (implementation block review Dec 6): one shared cap on cube-shadow omnis in the scene. A board light
# that casts a cube shadow (the dead-star Hollow Sun, #3062) joins CUBE_GROUP and takes a slot first; blasts get the rest.
const CUBE_SHADOW_MAX := 2
const CUBE_GROUP := "vs_cube_shadow"
const SHADOW_MIN_SCORE := 150.0  # peak times reach on an opted-in big blast (cruiser/capital death core, nova)
const SHADOW_MIN_REACH := 20.0

var enabled := true
var blast_shadows := true       # R555; VS_FX_BLAST_SHADOWS=off (or opts "blast_shadows") measures their cost
var pair: Array = []            # [attacker id, target id] of the latest volley
var _old_pair: Array = []
var _pair_at := -INF
var _pair_off := INF            # the key pair's distance from the camera's line of sight (same-beat volleys)
var _old_until := -1.0
var _dying := {}                # ship id -> effect time it stops being key
var _volleys := PackedFloat64Array()
var busy := 0.0                 # eased load pressure, 0 to 1
var strain := 0.0               # eased frame pressure, 0 to 1
var frame_ms := 0.0             # smoothed real wall-clock frame time (ms), 0 on manual clocks or before the first pair of frames
var _last_frame_usec := 0       # Time.get_ticks_usec() of the previous non-manual step
var _acc := {}                  # channel -> error-diffusion count
var counts := {}                # channel -> [kept, thinned, kept on the key shot]
var shadows_cast := 0           # blast lights that got a shadow (checks and the probe)
var _spheres: Array = []        # [centre, radius] of every key hull this frame
var _lines: Array = []          # [a, b] key lines of fire this frame
var _cam := Vector3.INF
var _unit := 1.0
var _now := 0.0
var _fx_ref: WeakRef = null     # the fx node (bind), so a volley or death between steps re-marks the key shot at once
var _stale := false


func bind(fx) -> void:
	_fx_ref = weakref(fx)
	_unit = maxf(float(fx.unit), 1e-4)


# ---------------------------------------------------------------- what the battle tells it (through fx.gd)

func note_volley(now: float, attacker_id: String, target_id: String) -> void:
	if enabled:
		_volleys.append(now)
	var next := [attacker_id, target_id]
	var off := _off_view(next)
	if not pair.is_empty() and now - _pair_at <= SAME_BEAT_S and off >= _pair_off:
		return   # the same salvo: the pair nearer the middle of the view keeps the key
	if not pair.is_empty() and pair != next:
		_old_pair = pair
		_old_until = now + HANDOVER_S
	pair = next
	_pair_at = now
	_pair_off = off
	_stale = true


# How far a pair's midpoint is from the camera's line of sight (INF without a camera or ships).
func _off_view(p: Array) -> float:
	var fx = _fx_ref.get_ref() if _fx_ref != null else null
	if fx == null or not is_instance_valid(fx.camera) or not fx.camera.is_inside_tree():
		return INF
	var a = _centre(fx, p[0])
	var b = _centre(fx, p[1])
	if a == null or b == null:
		return INF
	var mid: Vector3 = ((a[0] as Vector3) + (b[0] as Vector3)) * 0.5
	var cxf: Transform3D = fx.camera.global_transform
	var rel: Vector3 = mid - cxf.origin
	var fwd: Vector3 = -cxf.basis.z.normalized()
	return (rel - fwd * rel.dot(fwd)).length()


func note_death(now: float, id: String) -> void:
	if not enabled:
		return
	_dying[id] = now + DYING_HOLD_S
	_stale = true


# The next battle on a kept stage (issue 3055/3079 reset_encounter calls this through fx): no key pair, no dying ships,
# no load and no counts carry over, so battle B is idle until its own first volley (Artoo on PR 3085). The measured
# frame time stays: it is the machine's, and it eases on the next frames.
func reset() -> void:
	pair = []
	_old_pair = []
	_pair_at = -INF
	_pair_off = INF
	_old_until = -1.0
	_dying.clear()
	_volleys = PackedFloat64Array()
	busy = 0.0
	_acc.clear()
	counts.clear()
	shadows_cast = 0
	_spheres.clear()
	_lines.clear()
	_stale = false
	_last_frame_usec = 0


func idle() -> bool:
	return not enabled or pair.is_empty()


# ---------------------------------------------------------------- once a frame (fx.step)

func step(fx, real_delta: float) -> void:
	if not enabled:
		_last_frame_usec = 0
		return
	_now = float(fx.now)
	_unit = maxf(float(fx.unit), 1e-4)
	var cam: Camera3D = fx.camera
	_cam = cam.global_position if is_instance_valid(cam) and cam.is_inside_tree() else Vector3.INF
	# load: volleys still in flight
	var keep_from := 0
	while keep_from < _volleys.size() and _now - _volleys[keep_from] > IN_FLIGHT_S:
		keep_from += 1
	if keep_from > 0:
		_volleys = _volleys.slice(keep_from)
	var ease := 1.0 - exp(-maxf(real_delta, 0.0) / EASE_S)
	busy = lerpf(busy, smoothstep(BUSY, BUSY_FULL, float(_volleys.size())), ease)
	# frame: real wall-clock frame time (same Time.get_ticks_usec() clock scene_gate reads; skipped on manual clocks)
	_measure(fx)
	strain = lerpf(strain, smoothstep(FRAME_GATE_MS, FRAME_FULL_MS, frame_ms), ease)
	for id in _dying.keys():
		if _now > float(_dying[id]):
			_dying.erase(id)
	if _old_until >= 0.0 and _now > _old_until:
		_old_pair = []
		_old_until = -1.0
	_rebuild(fx)


# Where the key shot is now: its hulls (spheres) and its line of fire.
func _rebuild(fx) -> void:
	_stale = false
	_spheres.clear()
	_lines.clear()
	if idle():
		return
	_add_pair(fx, pair)
	_add_pair(fx, _old_pair)
	for id in _dying:
		var c = _centre(fx, id)
		if c != null:
			_spheres.append([c[0], float(c[1]) * DYING_REACH + KEY_MARGIN * _unit])


func _add_pair(fx, p: Array) -> void:
	if p.size() < 2:
		return
	var a = _centre(fx, p[0])
	var b = _centre(fx, p[1])
	for c in [a, b]:
		if c != null:
			_spheres.append([c[0], float(c[1]) * 0.6 + KEY_MARGIN * _unit])
	if a != null and b != null:
		_lines.append([a[0], b[0]])


# [world centre, hull length] of a ship the fx node knows, or null
func _centre(fx, id: String):
	var s = fx.ships.get(id)
	if s == null or not is_instance_valid(s.root) or not s.root.is_inside_tree():
		return null
	return [s.root.global_position, float(s.hull.L) if s.hull != null else 10.0]


# Issue 3063 finish run 2: gate on real wall-clock inter-frame time (the same Time.get_ticks_usec() clock that
# scene_gate's frame_ms column reads), not viewport render CPU/GPU time. Skipped on manual-clock stills and unit tests
# (fx.manual == true) so fixed-step captures keep deterministic shadow eligibility.
func _measure(fx, now_usec := -1) -> void:
	if fx != null and bool(fx.manual):
		_last_frame_usec = 0
		return
	var t_usec: int = Time.get_ticks_usec() if now_usec < 0 else now_usec
	if _last_frame_usec <= 0:
		_last_frame_usec = t_usec
		return
	var ms := float(t_usec - _last_frame_usec) / 1000.0
	_last_frame_usec = t_usec
	if ms > 0.0 and ms < FRAME_PAUSE_MS:
		ms = minf(ms, FRAME_CAP_MS)
		frame_ms = ms if frame_ms <= 0.0 else lerpf(frame_ms, ms, 0.1)


# ---------------------------------------------------------------- what a spawn asks

func is_key(p: Vector3) -> bool:
	if idle():
		return true
	if _stale and _fx_ref != null and _fx_ref.get_ref() != null:
		_rebuild(_fx_ref.get_ref())
	for s in _spheres:
		if p.distance_squared_to(s[0]) <= float(s[1]) * float(s[1]):
			return true
	var m := LINE_MARGIN * _unit
	for l in _lines:
		var a: Vector3 = l[0]
		var e: Vector3 = (l[1] as Vector3) - a
		var t := clampf((p - a).dot(e) / maxf(e.length_squared(), 1e-6), 0.0, 1.0)
		if p.distance_squared_to(a + e * t) <= m * m:
			return true
	return false


# How thinned the background is at p, 0 (all of it) to 1 (FLOOR of it). Always 0 on the key shot.
func thin_at(p: Vector3) -> float:
	if is_key(p):
		return 0.0
	var far := 0.0
	if _cam.is_finite():
		far = smoothstep(FAR, FAR_FULL, p.distance_to(_cam) / _unit)
	return maxf(far, maxf(busy, strain))


# Is this spawn born? channel: "spark", "flipbook", "gas" (counts and spreads are per channel).
func keep(channel: String, p: Vector3) -> bool:
	var row: Array = counts.get(channel, [0, 0, 0])
	counts[channel] = row
	var thin := thin_at(p)
	if thin <= 0.0:
		row[0] += 1
		if not idle() and is_key(p):
			row[2] += 1
		return true
	var share := lerpf(1.0, FLOOR, thin)
	var acc := float(_acc.get(channel, 0.0)) + share
	if acc >= 1.0:
		_acc[channel] = acc - 1.0
		row[0] += 1
		return true
	_acc[channel] = acc
	row[1] += 1
	return false


# A cavity or wreck glow light's share of its own strength (it fades with the background, never pops).
func light_k(p: Vector3) -> float:
	return 1.0 - thin_at(p)


# Heat distortion away from the key shot stops once the background is half thinned (Neon: lensing only on fatal hits).
func lens_ok(p: Vector3) -> bool:
	var ok := thin_at(p) < 0.5
	var row: Array = counts.get("lens", [0, 0, 0])
	counts["lens"] = row
	row[0 if ok else 1] += 1
	return ok


# Background gas goes to the one batched card list (fx_gas_batch.gd); the key shot keeps its own pictures.
func batch_gas(p: Vector3) -> bool:
	return not idle() and not is_key(p)


# R555: how many blast lights may cast a shadow now, inside the frame gate.
func shadow_slots() -> int:
	if not enabled or not blast_shadows:
		return 0
	if frame_ms <= 0.0 or frame_ms < SHADOW_ROOM_MS:
		return SHADOW_MAX
	return 1 if frame_ms < FRAME_GATE_MS else 0


# Cube-shadow omnis casting now (members of CUBE_GROUP), leaving out the lights in mine (the effects pool, whose blasts
# count by their own claims). #3062's render/look.gd cube_shadows_left reads the same group with the same cap.
static func board_cube_shadows(tree: SceneTree, mine: Array = []) -> int:
	if tree == null:
		return 0
	var n := 0
	for l in tree.get_nodes_in_group(CUBE_GROUP):
		if mine.has(l):
			continue
		if l is OmniLight3D and (l as OmniLight3D).shadow_enabled and (l as OmniLight3D).is_visible_in_tree() \
				and (l as OmniLight3D).omni_shadow_mode == OmniLight3D.SHADOW_CUBE:
			n += 1
	return n


# A blast big enough to cast a shadow: an explicitly opted-in large explosion (cruiser/capital death core or nova),
# decaying flash with its own long reach, never an ordinary weapon or torpedo hit.
static func shadow_score(peak: float, reach: float, shape: int, blast_shadow := false) -> float:
	if not blast_shadow:
		return 0.0
	if shape != 0 and shape != 3:
		return 0.0
	if reach < SHADOW_MIN_REACH:
		return 0.0
	var score := peak * reach
	return score if score >= SHADOW_MIN_SCORE else 0.0


func report() -> Dictionary:
	return {"idle": idle(), "pair": pair.duplicate(), "dying": _dying.keys(), "volleys_in_flight": _volleys.size(),
		"busy": busy, "strain": strain, "frame_ms": frame_ms, "counts": counts.duplicate(true), "shadows_cast": shadows_cast}
