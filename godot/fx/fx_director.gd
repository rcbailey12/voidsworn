extends RefCounted
# Issue 3063 (R554 item 3, Neon graphics moonshot section 5 item 5): the effects director. One small object on the fx
# node (fx.director) that reduces background effects only under measured frame pressure.
#
# The key shot is the latest volley's attacker and target, the line between them (the shots in flight), and every
# ship that is dying. The battle plays volleys one after another and aims at each (battle.gd _aim_on), so the latest is
# the one on show. Volleys fired on the same beat (SAME_BEAT_S, a whole fleet's salvo in a stress scene) do not each
# take the key: the pair nearest the middle of the camera's view keeps it. The previous pair stays key for HANDOVER_S,
# so its shots land as fired. Nothing near the key shot is ever thinned. When frame work exceeds the gate, the
# larger of distance and load raises the background response from 65 to 100 percent of frame pressure:
#   distance  from the camera, past FAR (Neon: about 140 units) to full at FAR_FULL;
#   load      volleys in flight in the last IN_FLIGHT_S, past BUSY (Neon: more than 6) to full at BUSY_FULL;
#   frame     when unpaced (timing benches, VSync off and Engine.max_fps == 0), the real wall-clock frame interval
#             (same Time.get_ticks_usec() clock scene_gate's frame_ms reads); when paced (VSync on or Engine.max_fps > 0),
#             the frame's work time -- max(main_ms + viewport render CPU + frame setup CPU, viewport GPU time) -- or
#             the wall-clock interval if the frame missed its pacing slot, measured past the frame gate (RULEBOOK 3.9,
#             12.5 ms) to 16.7 ms. main_ms is measured per frame by two child mark nodes on fx (lowest priority start
#             mark on _physics_process/_process, highest priority end mark on _process), excluding RenderingServer sync/
#             draw and any VSync wait.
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
const DEFAULT_REFRESH_HZ := 60.0   # fallback if DisplayServer reports no refresh rate while VSync is on
const MISSED_SLOT_FRAC := 0.2      # paced interval > target + max(20% of target, 2.5 ms) counts as a missed slot
const MISSED_SLOT_MIN_MS := 2.5
const SHADOW_ROOM_MS := 10.0
const SHADOW_MAX := 2          # R555: the one or two biggest blasts
# Neon blocker 2 (implementation block review Dec 6): one shared cap on cube-shadow omnis in the scene. A board light
# that casts a cube shadow (the dead-star Hollow Sun, #3062) joins CUBE_GROUP and takes a slot first; blasts get the rest.
const CUBE_SHADOW_MAX := 2
const CUBE_GROUP := "vs_cube_shadow"
const SHADOW_MIN_SCORE := 150.0  # peak times reach on an opted-in big blast (cruiser/capital death core, nova)
const SHADOW_MIN_REACH := 20.0
const PRIORITY_FIRST := -2147483648  # INT32_MIN: runs before every other node in the SceneTree
const PRIORITY_LAST := 2147483647    # INT32_MAX: runs after every other node in the SceneTree


# Per-frame main-thread work marks owned as children of fx (kept across reset_encounter via fx._stage_kids).
# SceneTree runs _physics_process and _process in global ascending priority order, and no other node in the project
# sets process_priority or process_physics_priority (all stay at 0). _StartMark therefore runs first each iteration
# (the first _physics_process if physics ran, else the first _process) and _EndMark runs last (the last _process,
# with no _physics_process callback), excluding RenderingServer::sync()/draw() and any VSync present wait.
class _StartMark extends Node:
	var _m: Array

	func _init(marks: Array) -> void:
		name = "director_start_mark"
		_m = marks
		process_physics_priority = PRIORITY_FIRST
		process_priority = PRIORITY_FIRST

	func _notification(what: int) -> void:
		if what == NOTIFICATION_EXIT_TREE or what == NOTIFICATION_DISABLED:
			_m[0] = -1
			_m[3] = 0

	func _physics_process(_delta: float) -> void:
		if int(_m[0]) < 0:
			_m[0] = Time.get_ticks_usec()
			_m[3] = 1

	func _process(_delta: float) -> void:
		if int(_m[0]) < 0:
			_m[0] = Time.get_ticks_usec()
			_m[3] = 2


class _EndMark extends Node:
	var _m: Array

	func _init(marks: Array) -> void:
		name = "director_end_mark"
		_m = marks
		process_priority = PRIORITY_LAST

	func _notification(what: int) -> void:
		if what == NOTIFICATION_EXIT_TREE or what == NOTIFICATION_DISABLED:
			_m[0] = -1
			_m[3] = 0

	func _process(_delta: float) -> void:
		var start_usec := int(_m[0])
		if start_usec >= 0:
			_m[1] = maxi(Time.get_ticks_usec() - start_usec, 0)
			_m[2] = 1
			_m[4] = int(_m[3])
			_m[0] = -1
			_m[3] = 0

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
var frame_ms := 0.0             # smoothed effective frame work time (ms), 0 on manual clocks or before the first pair of frames
var _last_frame_usec := 0       # Time.get_ticks_usec() of the previous non-manual step
var _last_physics_frames := -1  # test-sample physics frame counter (only used when sample passes "physics_frames")
var _marks: Array = [-1, 0, 0, 0, 0]  # [iter_start_usec, last_main_usec, has_sample, cur_kind (1=phys,2=proc), last_kind]
var _sample_main_ms := -1.0     # test-sample override for main_ms; -1 when reading live marks
var _start_mark: Node = null
var _end_mark: Node = null
var main_ms: float:
	get:
		if _sample_main_ms >= 0.0:
			return _sample_main_ms
		return float(int(_marks[1])) / 1000.0 if int(_marks[2]) != 0 else 0.0
var _measure_rid := RID()       # viewport RID with RenderingServer render-time measurement enabled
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
	var u = fx.get("unit") if fx != null else null
	_unit = maxf(float(u) if u != null else 1.0, 1e-4)
	_attach_marks(fx)
	if enabled and not bool(fx.get("manual")) and (_live_vsync_on() or Engine.max_fps > 0):
		var vrid := _viewport_rid(fx)
		if vrid.is_valid() and vrid != _measure_rid:
			_measure_rid = vrid
			RenderingServer.viewport_set_measure_render_time(vrid, true)


func _marks_attached(fx) -> bool:
	if not (fx is Node):
		return false
	var parent := fx as Node
	return is_instance_valid(_start_mark) and _start_mark.get_parent() == parent \
		and is_instance_valid(_end_mark) and _end_mark.get_parent() == parent


func _attach_marks(fx) -> void:
	if not enabled or not (fx is Node):
		return
	var parent := fx as Node
	for c in parent.get_children():
		if c.has_meta("vs_director_mark") and c != _start_mark and c != _end_mark:
			parent.remove_child(c)
			c.queue_free()
	if not is_instance_valid(_start_mark) or _start_mark.get_parent() != parent:
		if is_instance_valid(_start_mark):
			_start_mark.queue_free()
		_start_mark = _StartMark.new(_marks)
		_start_mark.set_meta("vs_director_mark", true)
		parent.add_child(_start_mark)
	if not is_instance_valid(_end_mark) or _end_mark.get_parent() != parent:
		if is_instance_valid(_end_mark):
			_end_mark.queue_free()
		_end_mark = _EndMark.new(_marks)
		_end_mark.set_meta("vs_director_mark", true)
		parent.add_child(_end_mark)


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
	_last_physics_frames = -1
	_marks[0] = -1
	_marks[1] = 0
	_marks[2] = 0
	_marks[3] = 0
	_marks[4] = 0
	_sample_main_ms = -1.0


func idle() -> bool:
	return not enabled or pair.is_empty()


# ---------------------------------------------------------------- once a frame (fx.step)

func step(fx, real_delta: float, now_usec := -1, sample: Dictionary = {}) -> void:
	if not enabled:
		_last_frame_usec = 0
		_last_physics_frames = -1
		return
	_now = float(fx.now)
	_unit = maxf(float(fx.unit), 1e-4)
	var cam = fx.get("camera")
	_cam = (cam as Camera3D).global_position if cam is Camera3D and is_instance_valid(cam) and (cam as Camera3D).is_inside_tree() else Vector3.INF
	# load: volleys still in flight
	var keep_from := 0
	while keep_from < _volleys.size() and _now - _volleys[keep_from] > IN_FLIGHT_S:
		keep_from += 1
	if keep_from > 0:
		_volleys = _volleys.slice(keep_from)
	var ease := 1.0 - exp(-maxf(real_delta, 0.0) / EASE_S)
	busy = lerpf(busy, smoothstep(BUSY, BUSY_FULL, float(_volleys.size())), ease)
	# frame: work time on paced frames (VSync / fps cap), wall-clock interval on unpaced benches; skipped on manual clocks
	_measure(fx, now_usec, sample)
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


static func _live_vsync_on() -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	var mode := DisplayServer.window_get_vsync_mode()
	return mode == DisplayServer.VSYNC_ENABLED or mode == DisplayServer.VSYNC_ADAPTIVE


static func _target_interval_ms(vsync_on: bool, refresh_hz: float, max_fps: int) -> float:
	var target := 0.0
	if vsync_on:
		var hz := refresh_hz if refresh_hz >= 10.0 else DEFAULT_REFRESH_HZ
		target = 1000.0 / hz
	if max_fps > 0:
		target = maxf(target, 1000.0 / float(max_fps))
	return target


static func _viewport_rid(fx) -> RID:
	if fx == null:
		return RID()
	var cam = fx.get("camera")
	if not (cam is Camera3D) or not is_instance_valid(cam) or not (cam as Camera3D).is_inside_tree():
		return RID()
	var vp := (cam as Camera3D).get_viewport()
	return vp.get_viewport_rid() if vp != null else RID()


# Issue 3063 finish run 4: measure main-thread work directly with per-frame start/end marks instead of Performance
# TIME_PROCESS / TIME_PHYSICS_PROCESS (which include RenderingServer::sync()/draw() and therefore the VSync present wait).
# - Unpaced (VSync off and Engine.max_fps == 0, e.g. scene_gate): use the wall-clock inter-frame interval
#   (Time.get_ticks_usec(), same clock scene_gate's frame_ms reads) against FRAME_GATE_MS (12.5 ms).
# - Paced (VSync enabled/adaptive or Engine.max_fps > 0, the shipped game): use work time = max(main_ms + render_cpu_ms,
#   gpu_ms), where main_ms = end_mark - start_mark for the latest completed iteration, render_cpu_ms = viewport render CPU +
#   frame setup CPU, and gpu_ms = viewport GPU time. If a paced frame misses its slot (interval > target + max(20% of
#   target, 2.5 ms)), use max(work_ms, interval_ms) so missed vblanks and cap overruns still count as overloaded.
# - Skipped on manual-clock stills and unit tests (fx.manual == true) so fixed-step captures stay deterministic.
# - Tests may pass a non-empty `sample` Dictionary with fixed numbers (vsync, refresh_hz, max_fps, main_ms or
#   proc_ms/phys_ms/phys_ran/physics_frames, render_cpu_ms, gpu_ms) to exercise every path headlessly.
func _measure(fx, now_usec := -1, sample: Dictionary = {}) -> void:
	if fx != null and bool(fx.get("manual")):
		_last_frame_usec = 0
		_last_physics_frames = -1
		return
	var use_sample := not sample.is_empty()
	if not use_sample and not _marks_attached(fx):
		_attach_marks(fx)
	var vsync_on := bool(sample.get("vsync", false)) if use_sample else _live_vsync_on()
	var max_fps := int(sample.get("max_fps", 0)) if use_sample else Engine.max_fps
	var refresh_hz := DEFAULT_REFRESH_HZ
	if vsync_on:
		refresh_hz = float(sample.get("refresh_hz", DEFAULT_REFRESH_HZ)) if use_sample else DisplayServer.screen_get_refresh_rate(DisplayServer.window_get_current_screen())
	var target_ms := _target_interval_ms(vsync_on, refresh_hz, max_fps)
	var paced := target_ms > 0.0
	var vrid := RID()
	var just_armed := false
	if paced and not use_sample:
		vrid = _viewport_rid(fx)
		if vrid.is_valid() and vrid != _measure_rid:
			_measure_rid = vrid
			RenderingServer.viewport_set_measure_render_time(vrid, true)
			just_armed = true
	var t_usec: int = Time.get_ticks_usec() if now_usec < 0 else now_usec
	var has_phys_counter := use_sample and sample.has("physics_frames")
	var phys_frames := int(sample["physics_frames"]) if has_phys_counter else -1
	if _last_frame_usec <= 0:
		_last_frame_usec = t_usec
		if has_phys_counter:
			_last_physics_frames = phys_frames
		return
	var interval_ms := float(t_usec - _last_frame_usec) / 1000.0
	var phys_ran := false
	if use_sample and sample.has("phys_ran"):
		phys_ran = bool(sample["phys_ran"])
	elif has_phys_counter:
		phys_ran = _last_physics_frames >= 0 and phys_frames > _last_physics_frames
	_last_frame_usec = t_usec
	if has_phys_counter:
		_last_physics_frames = phys_frames
	if interval_ms <= 0.0 or interval_ms >= FRAME_PAUSE_MS:
		return
	var ms := interval_ms
	if paced:
		var m_ms := 0.0
		if use_sample:
			if sample.has("main_ms"):
				m_ms = maxf(float(sample["main_ms"]), 0.0)
			else:
				var proc_ms := maxf(float(sample.get("proc_ms", 0.0)), 0.0)
				var phys_ms := maxf(float(sample.get("phys_ms", 0.0)), 0.0) if phys_ran else 0.0
				m_ms = proc_ms + phys_ms
			_sample_main_ms = m_ms
		else:
			_sample_main_ms = -1.0
			m_ms = main_ms
		var render_cpu_ms := 0.0
		var gpu_ms := 0.0
		if use_sample:
			render_cpu_ms = float(sample.get("render_cpu_ms", 0.0))
			gpu_ms = float(sample.get("gpu_ms", 0.0))
		elif vrid.is_valid() and not just_armed:
			render_cpu_ms = RenderingServer.viewport_get_measured_render_time_cpu(vrid) + RenderingServer.get_frame_setup_time_cpu()
			gpu_ms = RenderingServer.viewport_get_measured_render_time_gpu(vrid)
		var work_ms := maxf(maxf(m_ms, 0.0) + maxf(render_cpu_ms, 0.0), maxf(gpu_ms, 0.0))
		var slot_limit := target_ms + maxf(target_ms * MISSED_SLOT_FRAC, MISSED_SLOT_MIN_MS)
		var missed_slot := interval_ms > slot_limit
		if missed_slot:
			ms = maxf(work_ms, interval_ms)
		else:
			if just_armed or (not use_sample and int(_marks[2]) == 0):
				return
			ms = work_ms
	if ms > 0.0:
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


# Issue 4326: is_key for the first `n` points in one call: 1 for a key point, 0 for the rest.
func keys_of(points: PackedVector3Array, n: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(n)
	if idle():
		out.fill(1)
		return out
	if _stale and _fx_ref != null and _fx_ref.get_ref() != null:
		_rebuild(_fx_ref.get_ref())
	for s: Array in _spheres:
		var c: Vector3 = s[0]
		var r2 := float(s[1]) * float(s[1])
		for i in n:
			if points[i].distance_squared_to(c) <= r2:
				out[i] = 1
	var m := LINE_MARGIN * _unit
	var m2 := m * m
	for l: Array in _lines:
		var a: Vector3 = l[0]
		var e: Vector3 = (l[1] as Vector3) - a
		var len2 := maxf(e.length_squared(), 1e-6)
		for i in n:
			if out[i] == 0 and points[i].distance_squared_to(a + e * clampf((points[i] - a).dot(e) / len2, 0.0, 1.0)) <= m2:
				out[i] = 1
	return out


# How thinned the background is at p, 0 (all of it) to 1 (FLOOR of it). Always 0 on the key shot.
func thin_at(p: Vector3) -> float:
	if strain <= 0.0 or is_key(p):
		return 0.0
	var far := 0.0
	if _cam.is_finite():
		far = smoothstep(FAR, FAR_FULL, p.distance_to(_cam) / _unit)
	return clampf(strain * lerpf(0.65, 1.0, maxf(far, busy)), 0.0, 1.0)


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
		"busy": busy, "strain": strain, "frame_ms": frame_ms, "main_ms": main_ms, "counts": counts.duplicate(true), "shadows_cast": shadows_cast}
