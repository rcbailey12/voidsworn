# Wave 2 (2822): torpedoes and rockets leave detached samples. The star carries a short prismatic wake.
extends RefCounted

const BOOK := preload("res://fx/layers/book.gd")
const BODY := preload("res://fx/layers/body.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const KINDS := {"torp": "lw_trail_exhaust_torp", "rockets": "lw_trail_exhaust_rockets", "star": "lw_trail_wake_star"}
const TORP_IGNITION_GAP_S := 0.23
const ROCKET_IGNITION_GAP_S := 0.21
const TORP_STEP_S := 0.25
const ROCKET_STEP_S := 0.23
const LOW_STEP := 1.5    # Low leaves a puff half as often again


# Issue 4197: Low loads no combat cards, so a torpedo or rocket wake there is the baked cool puff (the flipbook every
# quality keeps resident), in the round's own engine colour and sparser.
static func _low_puff(fx, shot: Dictionary, tint: Color, at: Vector3, dir: Vector3, time: float) -> void:
	var k := float(shot["k"])
	var puff: Vector3 = at - dir * k * fx.unit
	var drift: Vector3 = -dir * 2.0 * k * fx.unit
	if shot.has("axis"):
		var axis: Vector3 = shot["axis"]
		puff -= axis * maxf((puff - Vector3(shot["c"])).dot(axis) + 1.7 * k * fx.unit * 1.45, 0.0)
		drift -= axis * maxf(drift.dot(axis), 0.0)
	var state: int = fx.rng.state
	load("res://fx/fx_weapons.gd")._burst(fx, puff, -dir, time, 1.7 * k, "cool", 0.30, tint, 0.5, 0.0, drift, 0.12)
	fx.rng.state = state


static func kind_for(look: String) -> String:
	var kind: String = KINDS.get(look, "")
	if kind.is_empty():
		return ""
	# Issue 1542 / 3563: torp and rockets wakes render via Stage 2 COMBAT_VFX wpn_trail_exhaust_plume
	# in sample(); their legacy lw_trail_exhaust_* folders are excluded from exported PCKs.
	if look in ["torp", "rockets"]:
		return kind if COMBAT_VFX.has_asset("wpn_trail_exhaust_plume") else ""
	return kind if BOOK.has(kind) else ""


static func build_star(fx, node: Node3D) -> void:
	var kind := kind_for("star")
	if kind.is_empty():
		return
	var tail := BODY.card(fx, node, kind, 2, Vector2.ZERO, 0.0) # the live throttle sets size and opacity
	tail.hide()
	node.set_meta("baked_star_tail", tail)


static func arm_star(fx, shot: Dictionary, node: Node3D) -> void:
	BODY.arm_card(fx, node.get_meta("baked_star_tail"), shot, float(shot["t0"]))


# Match px_world in the card and sprite shaders. Bound depth through the end of the drift.
static func pixel_floor(fx, at: Vector3, pixels: float, travel: float) -> float:
	var cam: Camera3D = fx.camera
	if not is_instance_valid(cam) or not cam.is_inside_tree(): return 0.0
	var projection := cam.get_camera_projection()
	var depth := 1.0 if projection.w.w > 0.5 else cam.global_position.distance_to(at) + travel
	return pixels * fx.min_px * depth / (540.0 * maxf(absf(projection.y.y), 0.0001))


static func sample(fx, shot: Dictionary, at: Vector3, dir: Vector3, time: float) -> void:
	var lk := String(shot.get("lk", ""))
	if maxf(time, fx.now) >= minf(float(shot["t1"]), float(shot.get("dead_at", INF))):
		return
	var ribbon := shot.has("trail")
	if ribbon and (shot.has("baked_wake") or lk != "torp" or fx.quality == "low"):
		return
	if lk in ["torp", "rockets"]:
		var t0 := float(shot.get("t0", 0.0))
		var gap_s := TORP_IGNITION_GAP_S if lk == "torp" else ROCKET_IGNITION_GAP_S
		var step_s := TORP_STEP_S if lk == "torp" else ROCKET_STEP_S
		if fx.quality == "low": step_s *= LOW_STEP
		if time < t0 + gap_s or time < float(shot.get("combat_wake_last", -INF)) + step_s:
			return
		shot["combat_wake_last"] = time
		var tint: Color = shot["eng"]
		if lk == "rockets":
			tint = tint.lerp(Color(0.30, 0.27, 0.25), 0.8)
		if fx.quality == "low":
			_low_puff(fx, shot, tint, at, dir, time)
			return
		if ribbon:
			shot["trail"]["hist"].clear()
			fx.rng.randf() # the retired faction puff's draw
		var extent: float = 1.65 * 1.15 * float(shot["k"]) if ribbon else BOOK.flight_size(fx, shot)
		if shot.has("axis"):
			# Keep the whole expanded quad on the approach side of the contact, even for a grazing flight.
			var axis: Vector3 = shot["axis"]
			var travel: float = 1.6 * float(shot["k"]) * fx.unit * 0.22
			var reach := maxf(extent * fx.unit, pixel_floor(fx, at, 9.0, travel)) + travel * maxf(-dir.dot(axis), 0.0)
			at -= axis * maxf((at - Vector3(shot["c"])).dot(axis) + reach, 0.0)
		# Stage 2 (Issue 3563): single canonical wpn_trail_exhaust_plume wake (0 byte-identical baked_wake aliases).
		COMBAT_VFX.trail_exhaust(fx, at, -dir, time, float(shot["k"]), tint, lk, false, extent)
