# Wave 2 (2822): torpedoes and rockets leave detached samples. The star carries a short prismatic wake.
extends RefCounted

const BOOK := preload("res://fx/layers/book.gd")
const BODY := preload("res://fx/layers/body.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const KINDS := {"torp": "lw_trail_exhaust_torp", "rockets": "lw_trail_exhaust_rockets", "star": "lw_trail_wake_star"}
const LIFE := 0.28
const TORP_IGNITION_GAP_S := 0.23
const ROCKET_IGNITION_GAP_S := 0.21
const TORP_STEP_S := 0.25
const ROCKET_STEP_S := 0.23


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
	var tail := BODY.card(fx, node, kind, 2, Vector2(0.85, 0.85), 0.80)
	tail.hide()
	node.set_meta("baked_star_tail", tail)


static func arm_star(fx, shot: Dictionary, node: Node3D) -> void:
	BODY.arm_card(fx, node.get_meta("baked_star_tail"), shot, float(shot["t0"]))


static func sample(fx, shot: Dictionary, at: Vector3, dir: Vector3, time: float) -> void:
	if fx.quality == "low":
		return
	var lk := String(shot.get("lk", ""))
	var pfac := String(shot.get("faction", ""))
	if lk == "torp" and pfac in ["chorus", "eclipse", "meridian"]:
		return
	if lk in ["torp", "rockets"]:
		var t0 := float(shot.get("t0", 0.0))
		var gap_s := TORP_IGNITION_GAP_S if lk == "torp" else ROCKET_IGNITION_GAP_S
		if time < t0 + gap_s - 1e-4:
			return
		var step_s := TORP_STEP_S if lk == "torp" else ROCKET_STEP_S
		if shot.has("combat_wake_last") and time - float(shot["combat_wake_last"]) < step_s - 1e-4:
			return
		shot["combat_wake_last"] = time
		var extent: float = BOOK.flight_size(fx, shot)
		if shot.has("axis"):
			# Keep the whole expanded quad on the approach side of the contact, even for a grazing flight.
			var axis: Vector3 = shot["axis"]
			at -= axis * maxf((at - Vector3(shot["c"])).dot(axis) + extent * fx.unit, 0.0)
		var tint: Color = shot["eng"]
		if lk == "rockets":
			tint = tint.lerp(Color(0.30, 0.27, 0.25), 0.8)
		# Stage 2 (Issue 3563): single canonical wpn_trail_exhaust_plume wake (0 byte-identical baked_wake aliases).
		COMBAT_VFX.trail_exhaust(fx, at, -dir, time, float(shot["k"]), tint, lk, false, extent)
		return
	var extent: float = BOOK.flight_size(fx, shot)
	if shot.has("axis"):
		# Keep the whole expanded quad on the approach side of the contact, even for a grazing flight.
		var axis: Vector3 = shot["axis"]
		at -= axis * maxf((at - Vector3(shot["c"])).dot(axis) + extent * fx.unit, 0.0)
	var tint: Color = shot["eng"]
	# The bake already extends behind its centre. Cancel BOOK.draw's forward placement offset.
	BOOK.draw(fx, shot["baked_wake"], at - dir * extent * 0.42, dir, time, extent, LIFE, tint, 0.65)
