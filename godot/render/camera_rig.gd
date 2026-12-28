extends Camera3D
# The game's RTS camera (scene3d.js CamCtl): orbit about a target on or above the board, smoothed.
# Right-drag orbits, left-drag or WASD / arrow keys pan, the wheel zooms, T toggles top-down, Home resets, F focuses.
# Angles as in the game's Babylon ArcRotateCamera (alpha around, beta down from straight up), with the world's z mirrored
# (Godot is right-handed, the game's Babylon scene left-handed), so the board looks the same way round.

signal pose_applied
signal manual_input

const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")

const MIN_ORBIT_PITCH := 0.05
const MAX_ORBIT_PITCH := 1.36
const MAX_ZOOM_RADIUS := 900.0
# Issue 4590: the mouse is measured in window pixels, so both of these follow the window's height from their 1080p figures.
const DRAG_SLOP := 6.0   # px a press may wander at 1080p and still be a click (drag_slop scales it)

var a := -PI / 2.0
var b := 0.98
var r := 170.0
var home_r := 170.0
var home_b := 0.98
var t := Vector3.ZERO
var home := Vector3.ZERO
var bounds := Vector2(300, 220)
var min_r := 26.0
var topdown := false
var prev_b := 0.88
var _ca := -PI / 2.0
var _cb := 0.86
var _cr := 215.0
var _ct := Vector3.ZERO
var _drag := 0          # 0 none, 1 pan (left), 2 orbit (right)
var _drag_moved := 0.0  # px: the farthest this press has been from where it started
var _drag_from := Vector2.ZERO
var _left_down := false
var _right_down := false
# This left press panned, was cut into by the right button, or was cancelled. Its release is never a click. Only the next
# left press clears it, so a late, repeated or lost release stays safe (issue 4717).
var _left_spent := false
var input_enabled := true
var keyboard_enabled := true
var slow_until := 0.0
var _slow_ease := SLOW_EASE   # how fast the camera closes in while slow_until runs: a glide's pace, or the kill cut's own
var _clock := 0.0
var _move_subject: Node3D
var _manual_until := 0.0
# issue 1460: the trauma shake from fx.gd, as the camera's own h and v offsets in world units. fx writes it here and
# _apply adds it on top of screen_shift, so the sideways part is no longer wiped when the rig runs after fx.
var shake_offset := Vector2.ZERO
# issue 271 (E1 LEDGER): pixels to move the board's centre to the right of the screen's middle, so the point the camera
# looks at sits in the middle of the part the orders sheet leaves clear (hud.gd clear_shift). 0 keeps it centred.
var screen_shift := 0.0
const CUT_RETURN_S := 0.72
var _cut_return := Vector3.ZERO
var _cut_return_target := Vector3.ZERO
var _cut_return_elapsed := CUT_RETURN_S

var _close_dof := false     # a kill cut is on screen
var _sharp_left := 0.0      # real seconds a live death card still needs the lens sharp
var _soft_k := 1.0          # 0 sharp, 1 the zoom's own blur; eases back over DOF_RELEASE_S
var _nebula_today := OS.get_environment("VS_NEBULA_ROUTE") == "today"   # bench only; read once when the rig is made
var cinema_zoom_dof := false
var front_fill_distance := false
const DOF_AMOUNT := 0.075   # this and the next are the flagship podium's close-up (ui/campaign/flagship_podium.gd)
const DOF_ENTER_S := 0.55
const DOF_RELEASE_S := 0.4
const DOF_CLOSE_LIMIT := 157.5   # keep the lens sharp through the wider two-hex kill cut, even from manual zoom
const ZOOM_DOF_AMOUNT := 0.045
const ZOOM_DOF_NEAR_R := 34.0
const ZOOM_DOF_FAR_R := 60.0
const ZOOM_DOF_ROOM := 18.0
# Issue 2029 item 6 (Neon review): a pointer ray hitting the board plane farther out than this many times the bounds is
# treated as sky for the zoom-to-pointer anchor.
const HIT_MARGIN := 1.5


# Each camera owns its attributes, so a close-up cannot turn on blur in another viewport.
static func far_dof(focus_depth: float, subject_margin: float) -> CameraAttributesPractical:
	var lens := CameraAttributesPractical.new()
	lens.dof_blur_near_enabled = false
	lens.dof_blur_far_distance = focus_depth + subject_margin
	lens.dof_blur_far_transition = far_transition(subject_margin)
	lens.dof_blur_amount = 0.0
	return lens


static func far_transition(subject_margin: float) -> float:
	return maxf(40.0, 2.0 * subject_margin)


static func zoom_dof_amount(radius: float) -> float:
	return ZOOM_DOF_AMOUNT * (1.0 - smoothstep(ZOOM_DOF_NEAR_R, ZOOM_DOF_FAR_R, radius))


func eased_radius() -> float:
	return _cr


# Issue 4717 (R601): a death card writes no depth, so far blur would smear it with the sky behind it. The lens stays sharp
# for the whole kill cut and while any death card plays. Off without ease_out is for a battle that is leaving: it drops
# every hold at once.
func set_close_dof(active: bool, _subject_length := 0.0, ease_out := false) -> void:
	_close_dof = active
	if active:
		_soft_k = 0.0
	elif ease_out:
		return   # _step_close_dof brings the zoom's own blur back
	else:
		_sharp_left = 0.0
		_soft_k = 1.0
	_lens_off()


# A death card asks for this many real seconds of sharp lens (fx_death_vfx.gd hold_lens). A shorter ask never cuts a longer one.
func hold_lens_sharp(seconds: float) -> void:
	if not is_finite(seconds) or seconds <= 0.0:
		return
	_sharp_left = maxf(_sharp_left, seconds)
	_soft_k = 0.0
	_lens_off()


# Change the lens in place. Never swap `attributes`: the menu blur (t3_stage_focus.gd) follows this same resource.
func _lens_off() -> void:
	var lens := attributes as CameraAttributesPractical
	if lens != null:
		lens.dof_blur_far_enabled = false
		lens.dof_blur_amount = 0.0


func _step_close_dof(dt: float) -> void:
	var sharp := _close_dof or _sharp_left > 0.0
	_sharp_left = maxf(0.0, _sharp_left - dt)
	if sharp:
		_soft_k = 0.0
		_lens_off()
		return
	_soft_k = minf(1.0, _soft_k + dt / DOF_RELEASE_S)
	var amt := zoom_dof_amount(_cr) * smoothstep(0.0, 1.0, _soft_k) if cinema_zoom_dof else 0.0
	if amt <= 0.0001:
		_lens_off()
		return
	if attributes == null:
		attributes = far_dof(_cr, ZOOM_DOF_ROOM)
	var lens := attributes as CameraAttributesPractical
	lens.dof_blur_near_enabled = false
	lens.dof_blur_far_distance = _cr + ZOOM_DOF_ROOM
	lens.dof_blur_far_transition = far_transition(ZOOM_DOF_ROOM)
	lens.dof_blur_amount = amt
	lens.dof_blur_far_enabled = true


# Issue 1264: the far plane follows the zoom and pan, so the backdrop system is never cut off. The worst case from the
# board centre is a giant planet's ring at the largest framing a stop can give (issue 1272: a boss stop scales the
# planet's angle by up to PLANET_FRAME_MAX): world.gd DIST 3300 + 2.3 ring radii of 3300 * sin(0.18 * 1.5) = 5325 units (moons
# reach 1.15 * 3300 * (1 + sin(0.04)) = 3947, mountains about 2620). A camera r units out, looking at t (inside bounds),
# is at most r + |t| from the board origin, and the board centre is at most |bounds| from the origin; depth never
# exceeds straight-line distance. godot/world/test/backdrop_clip_check.gd builds ringed giants and holds this to the
# real meshes. Shadows (directional_shadow_max_distance 600) and volumetric fog (its own length) do not key off far.
const BACKDROP_REACH := 5400.0
# The largest planet framing scale any stop may use (world_sky.gd STOP_MOOD "frame" and STOP_FRAMES "scale", issue 1272).
# backdrop_clip_check fails if a stop table ever asks for more, and builds every ringed planet at this scale.
const PLANET_FRAME_MAX := 1.5
const FAR_MARGIN := 100.0
# Issue 1264: ROCK_SHADER fades a rock before this live near plane cuts it (global shader uniform, project.godot).
const NEAR_GLOBAL := &"cam_near"
# Artoo on PR 1306: the fade also needs this camera's eye and forward, so a shadow pass (drawn from the light) fades a
# rock against the same camera the near plane belongs to. cam_eye.w is 1 while a rig is current, 0 otherwise.
const EYE_GLOBAL := &"cam_eye"
const FWD_GLOBAL := &"cam_fwd"


func _ready() -> void:
	KeyBindings.ensure_defaults()
	fov = 45.0
	near = 0.5
	_apply()


func _exit_tree() -> void:
	if current:
		RenderingServer.global_shader_parameter_set(EYE_GLOBAL, Vector4.ZERO)


static func far_for(radius: float, target: Vector3, board_bounds: Vector2) -> float:
	return BACKDROP_REACH + radius + target.length() + board_bounds.length() + FAR_MARGIN


func reset_view(manual := false) -> void:
	_move_subject = null
	a = -PI / 2.0
	if manual:
		_manual_camera()   # may let a kill cut go, which starts its flight back and sets the board's heading
		_cancel_cut_return()
		a = _ca + angle_difference(_ca, -PI / 2.0)   # the short way round from what is on screen
	b = home_b
	r = home_r
	t = Vector3(home.x, 0.0, home.z)
	topdown = false


func snap() -> void:
	_cut_return_elapsed = CUT_RETURN_S
	_ca = a
	_cb = b
	_cr = r
	_ct = t
	_apply()


func cut_pose() -> Dictionary:
	return {"a": a, "b": b, "r": r, "t": t}


func applied_pose() -> Dictionary:
	return {"a": _ca, "b": _cb, "r": _cr, "t": _ct}


static func shot_cut_uses_impact(kind: String, source: Vector3, target: Vector3) -> bool:
	return kind in ["kill", "nova"] or Vector2(source.x, source.z).distance_to(Vector2(target.x, target.z)) < 0.01


# Low shoulder for a battery volley. A chase looks nearly along the shot from behind the firing ship, but
# keeps a shoulder offset so the attacker cannot hide the target. Only the target has to clear the frame on impact.
func shot_cut(kind: String, source: Vector3, target: Vector3, source_len: float, target_len: float, calm: bool, blockers: Array = []) -> Dictionary:
	if shot_cut_uses_impact(kind, source, target):
		return impact_cut(target, target_len, target_len >= 20.0, blockers, calm)
	var axis := target - source
	var dist := Vector2(axis.x, axis.z).length()
	var line := atan2(-axis.z, axis.x)
	var chase := kind in ["lance", "torp"]
	var shoulder := deg_to_rad(32.0 if chase else 62.0)
	var left := angle_difference(_ca, line + PI - shoulder)
	var right := angle_difference(_ca, line + PI + shoulder)
	var turn := left if absf(left) <= absf(right) else right
	var azimuth := _ca if calm else _ca + turn
	var beta := _cb if calm else (1.20 if chase else 1.29)
	var across := absf(sin(azimuth - line))
	var along := absf(cos(azimuth - line))
	var aspect := get_viewport().get_visible_rect().size.aspect()
	var span := 2.0 * tan(deg_to_rad(fov) * 0.5)
	# Allow for both the projected width and perspective (the foreground ship is closer than the focal point).
	var width := (dist * across + (source_len + target_len) * 0.52) / (span * maxf(aspect, 1.0) * 0.78)
	var height := (dist * along * cos(beta) + maxf(source_len, target_len) * 0.55 + absf(axis.y)) / (span * 0.72)
	var radius := maxf(width, height) + dist * along * 0.50
	return {"a": azimuth, "b": beta, "r": maxf(min_r, radius),
		"t": source.lerp(target, 0.57 if chase else 0.48)}


const IMPACT_BETA := 1.12
# Issue 4873: a hull spans about a third of the frame height, with room for the blast and nearby ships.
const IMPACT_FILL := 0.29
const IMPACT_FILL_CAPITAL := 0.32
const IMPACT_MIN_R := 51.0
# Issue 4558: how fast a held kill cut (or a glide) closes in, as a share of what is left each second. A big hull takes 1.4 s
# or more to break, so the slow ease is close by then. A frigate breaks at 0.92 s and a small Chorus hull at 0.35 s, and the
# slow ease was still nearly twice too far out. A plain cut runs at 7.
const SLOW_EASE := 1.7
const SMALL_KILL_EASE := 5.0
const SMALL_KILL_LEN := 16.5   # drawn length (hull_table.gd): a transport is 15.7, the shortest cruiser 17.3


func impact_cut(target: Vector3, length: float, capital: bool, blockers: Array, calm: bool, yaw := 0.0) -> Dictionary:
	var span := 2.0 * tan(deg_to_rad(fov) * 0.5)
	var fill := IMPACT_FILL_CAPITAL if capital else IMPACT_FILL
	var radius := clampf(maxf(length, 6.0) / (fill * span), maxf(min_r, IMPACT_MIN_R), 200.0)
	var best := _ca
	var beta := _cb if calm else IMPACT_BETA
	var score := INF
	if not calm:
		for quarter in [PI / 4.0, 3.0 * PI / 4.0, -PI / 4.0, -3.0 * PI / 4.0]:
			var turn := angle_difference(_ca, yaw + float(quarter))
			var azimuth := _ca + turn
			var eye := target + Vector3(cos(azimuth) * sin(beta), cos(beta), -sin(azimuth) * sin(beta)) * radius
			var seg := target - eye
			var cost := absf(turn)
			for blocker in blockers:
				var p: Vector3 = blocker[0]
				var k := clampf((p - eye).dot(seg) / seg.length_squared(), 0.0, 1.0)
				if k < 0.92 and (eye + seg * k).distance_to(p) < float(blocker[1]) * 0.6 + length * 0.15:
					cost += 10.0
			if cost < score:
				score = cost
				best = azimuth
	# by length, not radius: a transport and a cruiser flagship frame at the same radius. Reduce motion keeps the gentle ease.
	var ease_rate := SMALL_KILL_EASE if length < SMALL_KILL_LEN and not calm else SLOW_EASE
	return {"a": best, "b": beta, "r": radius, "t": target, "ease": ease_rate}


func enter_cut(pose: Dictionary, hold := false) -> void:
	_move_subject = null
	_cut_return_elapsed = CUT_RETURN_S
	_set_cut_pose(pose)
	_slow_ease = pose.get("ease", SLOW_EASE)
	slow_until = _clock + 1.2 if hold else _clock


func return_from_cut(pose: Dictionary) -> void:
	_cut_return = Vector3(_ca, _cb, _cr)
	_cut_return_target = _ct
	_cut_return_elapsed = 0.0
	_set_cut_pose(pose)
	slow_until = _clock


func _set_cut_pose(pose: Dictionary) -> void:
	a = pose["a"]
	b = pose["b"]
	r = pose["r"]
	t = pose["t"]


func focus(p: Vector3, rr := -1.0) -> void:
	_move_subject = null
	t = Vector3(p.x, maxf(p.y, 0.0), p.z)
	if rr > 0.0:
		r = rr


# F1: a slow glide to a point or ship above the board (the next ship handed over, a reinforcement arriving): the target moves
# there with the camera's slow easing for dur seconds; the zoom is kept unless rr is given (then only pulled in, never out)
func glide(p: Vector3, dur := 1.1, rr := -1.0) -> void:
	_move_subject = null
	t = Vector3(clampf(p.x, -bounds.x, bounds.x), maxf(p.y, 0.0), clampf(p.z, -bounds.y, bounds.y))
	if rr > 0.0 and rr < r:
		r = rr
	_slow_ease = SLOW_EASE
	slow_until = _clock + dur


func begin_move_follow(ship: Node3D) -> void:
	if input_enabled and not topdown and not manual_camera_active():
		_move_subject = ship


func end_move_follow(ship: Node3D) -> void:
	if _move_subject == ship:
		_move_subject = null


func _manual_camera() -> void:
	_move_subject = null
	_manual_until = _clock + 2.5
	if manual_input.has_connections():
		manual_input.emit()


# A held drag ends without its release: the window lost focus, or a modal took the mouse (issue 4283). Otherwise the drag
# would hold off the camera follow until the pointer next moved over the board.
func cancel_drag() -> void:
	_left_spent = _left_spent or _left_down
	_left_down = false
	_right_down = false
	_drag = 0
	_drag_moved = 0.0


# One button is up. The drag passes to the other if it is still held.
func _drop_button(left: bool) -> void:
	if left:
		_left_down = false
	else:
		_right_down = false
	if _drag != (1 if left else 2):
		return
	if left:
		_drag = 2 if _right_down else 0
	else:
		_drag = 1 if _left_down else 0
	_drag_moved = 0.0


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		cancel_drag()


func manual_camera_active() -> bool:
	return _drag != 0 or _clock < _manual_until


func _step_move_follow(dt: float) -> void:
	if not is_instance_valid(_move_subject):
		return
	var p := _move_subject.global_position
	p = Vector3(clampf(p.x, -bounds.x, bounds.x), maxf(p.y, 0.0), clampf(p.z, -bounds.y, bounds.y))
	t = t.lerp(p, 1.0 - exp(-dt * 3.0))
	t.y = maxf(t.y, 0.0)


# Split the play rectangle around the HUD panels so framing can use every clear part of the screen.
static func clear_regions(area: Rect2, covers: Array[Rect2]) -> Array[Rect2]:
	if not area.has_area():
		return []
	var regions: Array[Rect2] = [area]
	for cover in covers:
		var next: Array[Rect2] = []
		for r0 in regions:
			var c := r0.intersection(cover)
			if not c.has_area():
				next.append(r0)
				continue
			# The strips overlap at their corners so framing can use the full width/height of each opening.
			for strip in [Rect2(r0.position, Vector2(c.position.x - r0.position.x, r0.size.y)),
					Rect2(c.end.x, r0.position.y, r0.end.x - c.end.x, r0.size.y),
					Rect2(r0.position, Vector2(r0.size.x, c.position.y - r0.position.y)),
					Rect2(r0.position.x, c.end.y, r0.size.x, r0.end.y - c.end.y)]:
				if strip.has_area():
					next.append(strip)
		regions = next
	return regions


# Pan on the board plane so the well below it projects to the chosen opening third.
func frame_well(well: Vector3, anchor: Vector2) -> void:
	var ray := project_ray_normal(anchor)
	if ray.y >= -0.02: return
	var eye := project_ray_origin(anchor)
	var hit := eye + ray * ((well.y - eye.y) / ray.y)
	t = clamp_pan_target(t + Vector3(well.x - hit.x, 0, well.z - hit.z))
	snap()


func sees_clear(p: Vector3, regions: Array[Rect2]) -> bool:
	if is_position_behind(p):
		return false
	var at := unproject_position(p)
	for region in regions:
		if region.has_point(at):
			return true
	return false


# Find the smallest horizontal board-plane pan at the planned pose and today's zoom. If the two subjects cannot fit
# together, keep the first (the acting ship) in view and leave the other to the edge guide.
# Issue 4129 (#022): project all pan adjustments strictly onto the horizontal plane (dt.y = 0.0) and clamp
# t.y >= 0.0 so repeated clearance pans preserve positive ship lift and can never ratchet the pivot underground.
func keep_clear(subject: Vector3, other: Vector3, regions: Array[Rect2]) -> void:
	if regions.is_empty():
		return
	var start_y := maxf(t.y, 0.0)
	t.y = start_y
	_set_pose(a, b, r, t)
	if is_position_behind(subject):
		t = clamp_pan_target(Vector3(subject.x, start_y, subject.z))
		_set_pose(a, b, r, t)
	var horiz_up := Vector3(-cos(a), 0.0, sin(a))
	var step_y_k := 1.0 / clampf(cos(b) + 0.15, 0.5, 1.0)
	for _iter in 12:
		if sees_clear(subject, regions) and (other == Vector3.INF or sees_clear(other, regions)):
			break
		var first := _pan_ranges(subject, regions)
		var choices: Array[Rect2] = []
		if other != Vector3.INF and not is_position_behind(other):
			var second := _pan_ranges(other, regions)
			for f in first:
				for s in second:
					var common := f.intersection(s)
					if common.has_area():
						choices.append(common)
		if choices.is_empty():
			choices = first
		var best := Vector2.INF
		for c in choices:
			var delta := Vector2.ZERO.clamp(c.position, c.end)
			if delta.length_squared() < best.length_squared():
				best = delta
		if not best.is_finite() or best.length_squared() < 1e-6:
			break
		var dt := global_basis.x * best.x - horiz_up * (best.y * step_y_k)
		dt.y = 0.0
		t = Vector3(t.x + dt.x, start_y, t.z + dt.z)
		_set_pose(a, b, r, t)
	t.y = start_y
	_set_pose(_ca, _cb, _cr, _ct)


# A pan in the camera plane leaves depth unchanged. Convert each clear pixel rectangle to the pan range
# that would put this point inside it, accounting for the depth difference between ships.
func _pan_ranges(p: Vector3, regions: Array[Rect2]) -> Array[Rect2]:
	var at := unproject_position(p)
	var depth := -(get_camera_transform().affine_inverse() * p).z
	var per_pixel := depth * 2.0 * tan(deg_to_rad(fov) * 0.5) / get_viewport().get_visible_rect().size.y
	var out: Array[Rect2] = []
	for rr in regions:
		var inner := rr.grow(-1.0) if rr.size.x > 2.0 and rr.size.y > 2.0 else rr
		out.append(Rect2((at - inner.end) * per_pixel, inner.size * per_pixel))
	return out


# Point from the board's clear centre to the farthest clear point along the ray, stopping at the HUD
# if it covers that edge. Points behind the camera still give a useful left/right direction.
func edge_guide(p: Vector3, area: Rect2, regions: Array[Rect2]) -> Dictionary:
	var center := area.get_center()
	var dir: Vector2
	if is_position_behind(p):
		var local := get_camera_transform().affine_inverse() * p
		dir = Vector2(local.x, -local.y)
	else:
		var at := unproject_position(p)
		for region in regions:
			if region.has_point(at):
				return {}
		dir = at - center
	dir = dir.normalized() if dir.length_squared() > 0.0001 else Vector2.DOWN
	var reach := -1.0
	for region in regions:
		var start := 0.0
		var end := INF
		for axis in 2:
			if absf(dir[axis]) < 0.0001:
				if center[axis] < region.position[axis] or center[axis] > region.end[axis]:
					end = -1.0
					break
				continue
			var s0 := (region.position[axis] - center[axis]) / dir[axis]
			var s1 := (region.end[axis] - center[axis]) / dir[axis]
			start = maxf(start, minf(s0, s1))
			end = minf(end, maxf(s0, s1))
		if end >= start:
			reach = maxf(reach, end)
	return {"at": center + dir * reach, "dir": dir} if reach >= 0.0 else {}


# true when a board point is well inside the view (so a hand-over needs no glide)
func sees(p: Vector3, margin := 0.22) -> bool:
	if is_position_behind(p):
		return false
	var vs := get_viewport().get_visible_rect().size
	var sp := unproject_position(p)
	return sp.x > vs.x * margin and sp.x < vs.x * (1.0 - margin) and sp.y > vs.y * margin and sp.y < vs.y * (1.0 - margin)


func toggle_top() -> void:
	_manual_camera()
	if topdown:
		b = prev_b
		topdown = false
	else:
		prev_b = b
		b = MIN_ORBIT_PITCH
		topdown = true


func _cancel_cut_return() -> void:
	if _cut_return_elapsed >= CUT_RETURN_S:
		return
	_cut_return_elapsed = CUT_RETURN_S
	# Keep the board's heading but unwrap it against what's on screen, so normal easing cannot take the long way round.
	a = _ca + angle_difference(_ca, a)


func pan_by(dx: float, dz: float) -> void:
	_manual_camera()
	_cancel_cut_return()
	var s := r / 340.0
	# screen-up on the board, given the camera's azimuth (mirrored z)
	var fwd := Vector3(-cos(a), 0, sin(a))
	var right := Vector3(-sin(a), 0, -cos(a))
	t = clamp_pan_target(t + right * (dx * s) + fwd * (dz * s))


func clamp_pan_target(target: Vector3) -> Vector3:
	return Vector3(clampf(target.x, -bounds.x, bounds.x), maxf(target.y, 0.0), clampf(target.z, -bounds.y, bounds.y))


func clamp_zoom_radius(radius: float) -> float:
	return clampf(radius, min_r, MAX_ZOOM_RADIUS)


func orbit(dx: float, dy: float) -> void:
	_manual_camera()
	_cancel_cut_return()
	a -= dx * 0.0055
	b = clampf(b - dy * 0.0045, MIN_ORBIT_PITCH, MAX_ORBIT_PITCH)
	topdown = false


# Issue 2029 item 6: a wheel step zooms about the board point under the pointer, not about the screen's middle. The factor,
# the limits (min_r to 900) and the easing are today's; only the orbit target t moves, by the amount that puts the point
# under the pointer (on the plane through the target) back under it at the new distance. Over empty sky, where the pointer
# ray never reaches that plane, it is the plain zoom about the target.
func zoom_at(screen_pos: Vector2, factor: float) -> void:
	_manual_camera()
	_cancel_cut_return()
	var new_r := clamp_zoom_radius(r * factor)
	if is_equal_approx(new_r, r):
		r = new_r
		return
	# Both trial poses use the target angles (a, b), so an orbit still easing is not turned into a pan jump: only the
	# distance and the target differ between the two points.
	var anchor = _plane_hit(screen_pos, a, b, _cr, _ct, t.y)   # the point the player sees under the pointer now
	r = new_r
	if anchor == null:
		_apply()
		return
	var after = _plane_hit(screen_pos, a, b, new_r, t, t.y)   # where the same pixel will land once the zoom settles
	if after != null:
		var nt: Vector3 = t + ((anchor as Vector3) - (after as Vector3))
		nt.y = t.y
		t = clamp_pan_target(nt)
	_apply()   # put the live pose back after the trial poses


# The board point (on the plane y = plane_y) under a pixel for a camera pose (angles, distance, target), or null when that
# pixel looks at or above the horizon, or grazes the plane so far out that the hit lies beyond HIT_MARGIN times the board
# bounds (a wheel click over distant sky then falls back to the plain zoom, not a slam to the map edge). Poses the camera briefly; the caller calls _apply() to restore the live one.
func _plane_hit(screen_pos: Vector2, pa: float, pb: float, pr: float, pt: Vector3, plane_y: float) -> Variant:
	if not is_inside_tree():
		return null
	_set_pose(pa, pb, pr, pt)
	var o := project_ray_origin(screen_pos)
	var d := project_ray_normal(screen_pos)
	if d.y > -0.02:
		return null
	var hit := o + d * ((plane_y - o.y) / d.y)
	if absf(hit.x) > bounds.x * HIT_MARGIN or absf(hit.z) > bounds.y * HIT_MARGIN:
		return null
	return hit


static func _view_height(vp: Viewport) -> float:
	return maxf(1.0, vp.get_visible_rect().size.y) if vp != null else 1080.0


# How far a press may wander and still be a click: the same part of the screen at any window size (4 px at 720p, 12 px at 4K).
static func drag_slop(vp: Viewport) -> float:
	return DRAG_SLOP * _view_height(vp) / 1080.0


# Issue 4590 (Ryan's pick 10A): dragging across the same part of the screen moves the board as far at any window size as it did at 1080p.
static func drag_pan_scale(vp: Viewport) -> float:
	return 1080.0 / _view_height(vp)


# One quick move over the limit is a drag by itself, wherever the pointer ends up. Small ones back and forth never add up.
func _note_drag(mm: InputEventMouseMotion) -> void:
	_drag_moved = maxf(_drag_moved, maxf(mm.position.distance_to(_drag_from), mm.relative.length()))


# returns true when the camera used the event: a wheel step, or the release of a left press that is not a click
func handle_input(e: InputEvent) -> bool:
	# What the buttons do is true whether or not input is on, so it is read first. Else a drag or the latch outlives its press.
	if e is InputEventMouseButton and e.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		var left: bool = e.button_index == MOUSE_BUTTON_LEFT
		if not e.pressed:
			_drop_button(left)
			return left and _left_spent
		_drop_button(left)   # a new press proves that the last one ended, also when its release never came
		_left_spent = not left and (_left_spent or _left_down)
	elif e is InputEventMouseMotion:
		# Issue 4283, the last resort behind cancel_drag: a release this rig never saw shows in the next motion, which no
		# longer carries the held button. Let the drag go instead of following a free pointer. The battle sees that motion
		# first and drops its pending clicks with the drag (battle.gd _press_lost).
		if _left_down and not e.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_left_spent = true
			_drop_button(true)
		if _right_down and not e.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			_drop_button(false)
	if not input_enabled:
		return false
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			zoom_at(mb.position, exp(-120.0 * 0.0011))
			return true
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			zoom_at(mb.position, exp(120.0 * 0.0011))
			return true
		if mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_left_down = true
				_drag = 1
			else:
				_right_down = true
				_drag = 2
			_drag_moved = 0.0
			_drag_from = mb.position
	elif e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		if _drag == 2:
			orbit(mm.relative.x, mm.relative.y)
			_note_drag(mm)
		elif _drag == 1:
			_note_drag(mm)
			_left_spent = _left_spent or _drag_moved > drag_slop(get_viewport())
			if _left_spent:
				var k := drag_pan_scale(get_viewport())
				pan_by(-mm.relative.x * k, mm.relative.y * k)
	return false


# Shared keyboard gate for held camera controls (pan, orbit, zoom): independent of GUI focus and OS repeat delay.
# Text fields, modal overlays and modified shortcuts keep their keys. Ordinary buttons may keep focus.
static func _keyboard_input_ready(viewport: Viewport) -> bool:
	if viewport == null:
		return false
	if DisplayServer.get_name() != "headless" and not viewport.get_window().has_focus():
		return false
	# issue 1559 (Artoo on PR 1601): an open modal overlay (the battle menu, Career, a drawer) has the keyboard, so held
	# camera keys move its focus, never the camera behind it
	if ModalFocus.any_open():
		return false
	var owner := viewport.gui_get_focus_owner()
	if owner is LineEdit or owner is TextEdit or Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_ALT) or Input.is_key_pressed(KEY_META):
		return false
	return true


static func _poll_pan(arrows: bool) -> Vector2:
	var p := Vector2.ZERO
	if Input.is_action_pressed(&"vs_cam_up") or (arrows and Input.is_key_pressed(KEY_UP) and KeyBindings.is_pan_arrow_free(KEY_UP)):
		p.y += 1.0
	if Input.is_action_pressed(&"vs_cam_down") or (arrows and Input.is_key_pressed(KEY_DOWN) and KeyBindings.is_pan_arrow_free(KEY_DOWN)):
		p.y -= 1.0
	if Input.is_action_pressed(&"vs_cam_left") or (arrows and Input.is_key_pressed(KEY_LEFT) and KeyBindings.is_pan_arrow_free(KEY_LEFT)):
		p.x -= 1.0
	if Input.is_action_pressed(&"vs_cam_right") or (arrows and Input.is_key_pressed(KEY_RIGHT) and KeyBindings.is_pan_arrow_free(KEY_RIGHT)):
		p.x += 1.0
	return p.limit_length(1.0)


static func _poll_orbit() -> float:
	var d := 0.0
	if Input.is_action_pressed(&"vs_cam_orbit_left"):
		d -= 1.0
	if Input.is_action_pressed(&"vs_cam_orbit_right"):
		d += 1.0
	return d


static func _poll_zoom() -> float:
	var d := 0.0
	if Input.is_action_pressed(&"vs_cam_zoom_in"):
		d -= 1.0
	if Input.is_action_pressed(&"vs_cam_zoom_out"):
		d += 1.0
	return d


# Poll held camera pan actions via InputMap, independent of GUI focus and the OS repeat delay.
static func keyboard_pan(viewport: Viewport, arrows := true) -> Vector2:
	if not _keyboard_input_ready(viewport):
		return Vector2.ZERO
	if not KeyBindings.is_ready():
		KeyBindings.ensure_defaults()
	return _poll_pan(arrows)


static func keyboard_orbit(viewport: Viewport) -> float:
	if not _keyboard_input_ready(viewport):
		return 0.0
	if not KeyBindings.is_ready():
		KeyBindings.ensure_defaults()
	return _poll_orbit()


static func keyboard_zoom(viewport: Viewport) -> float:
	if not _keyboard_input_ready(viewport):
		return 0.0
	if not KeyBindings.is_ready():
		KeyBindings.ensure_defaults()
	return _poll_zoom()


static func is_pan_key(e: InputEventKey) -> bool:
	if e == null or e.ctrl_pressed or e.alt_pressed or e.meta_pressed:
		return false
	if not KeyBindings.is_ready():
		KeyBindings.ensure_defaults()
	for act in KeyBindings.CAMERA_CONTINUOUS_ACTIONS:
		if InputMap.has_action(act) and InputMap.event_is_action(e, act, false):
			return true
	var k := int(e.keycode) if e.keycode != KEY_NONE else int(e.physical_keycode)
	return KeyBindings.is_pan_arrow_free(k)


func _process(dt: float) -> void:
	_clock += dt
	if input_enabled and keyboard_enabled and is_visible_in_tree():
		var vp := get_viewport()
		if _keyboard_input_ready(vp):
			if not KeyBindings.is_ready():
				KeyBindings.ensure_defaults()
			var p := _poll_pan(true)
			if p != Vector2.ZERO:
				pan_by(p.x * dt * 300.0, p.y * dt * 300.0)
			var orb := _poll_orbit()
			if orb != 0.0:
				orbit(orb * dt * 260.0, 0.0)
			var zm := _poll_zoom()
			if zm != 0.0:
				_manual_camera()
				_cancel_cut_return()
				r = clamp_zoom_radius(r * exp(zm * dt * 1.15))
	_step_move_follow(dt)
	r = maxf(r, min_r)
	if _cut_return_elapsed < CUT_RETURN_S:
		_cut_return_elapsed = minf(_cut_return_elapsed + dt, CUT_RETURN_S)
		var f := smoothstep(0.0, CUT_RETURN_S, _cut_return_elapsed)
		_ca = _cut_return.x + angle_difference(_cut_return.x, a) * f
		_cb = lerpf(_cut_return.y, b, f)
		_cr = lerpf(_cut_return.z, r, f)
		_ct = _cut_return_target.lerp(t, f)
		if _cut_return_elapsed >= CUT_RETURN_S:
			_ca = a   # same rendered angle, with the board's original turn count
	else:
		var f := 1.0 - exp(-dt * (_slow_ease if _clock < slow_until else 7.0))
		_ca += (a - _ca) * f
		_cb += (b - _cb) * f
		_cr += (r - _cr) * f
		_ct += (t - _ct) * f
	_apply()
	_step_close_dof(dt)


func _apply() -> void:
	# Issue 368: fixed zoom bands reserve froxels for the board.
	if not _nebula_today:
		near = 15.0 if _cr >= 100.0 else (5.0 if _cr >= 45.0 else 1.0)
	far = far_for(_cr, _ct, bounds)
	if current:
		RenderingServer.global_shader_parameter_set(NEAR_GLOBAL, near)
	# Keep the far side of a cloud in range as the player zooms out.
	var env := get_world_3d().environment if is_inside_tree() else null
	if env != null and env.volumetric_fog_enabled and not _nebula_today:
		env.volumetric_fog_length = maxf(250.0, _cr + 200.0)
	var p := _set_pose(_ca, _cb, _cr, _ct)
	if current:
		RenderingServer.global_shader_parameter_set(EYE_GLOBAL, Vector4(p.x, p.y, p.z, 1.0))
		RenderingServer.global_shader_parameter_set(FWD_GLOBAL, (_ct - p).normalized())
	if pose_applied.has_connections():
		pose_applied.emit()


# Place the camera for a pose (angles, distance, target) and its screen shift; returns the eye. The one copy of the
# placement, so _apply and the zoom-to-pointer trial poses cannot drift apart.
func _set_pose(pa: float, pb: float, pr: float, pt: Vector3) -> Vector3:
	var p := pt + Vector3(cos(pa) * sin(pb), cos(pb), -sin(pa) * sin(pb)) * pr
	var up := Vector3.UP if pb > 0.02 else Vector3(-cos(pa), 0, sin(pa))
	look_at_from_position(p, pt, up)
	# a sideways shift of the camera in its own plane moves the target right on screen by screen_shift pixels at its
	# distance (the field of view is vertical, so half the window height spans tan(fov / 2) * distance)
	var vh := get_viewport().get_visible_rect().size.y if is_inside_tree() else 1080.0
	h_offset = -screen_shift / maxf(vh * 0.5, 1.0) * pr * tan(deg_to_rad(fov) * 0.5) + shake_offset.x
	v_offset = shake_offset.y
	return p
