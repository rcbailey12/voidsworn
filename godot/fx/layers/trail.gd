# Wave 2 (2822): torpedoes and rockets leave detached samples. The star carries a short prismatic wake.
extends RefCounted

const BOOK := preload("res://fx/layers/book.gd")
const BODY := preload("res://fx/layers/body.gd")
const KINDS := {"torp": "lw_trail_exhaust_torp", "rockets": "lw_trail_exhaust_rockets", "star": "lw_trail_wake_star"}
const LIFE := 0.28


static func kind_for(look: String) -> String:
	var kind: String = KINDS.get(look, "")
	return kind if not kind.is_empty() and BOOK.has(kind) else ""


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
	var extent: float = BOOK.flight_size(fx, shot)
	if shot.has("axis"):
		# Keep the whole expanded quad on the approach side of the contact, even for a grazing flight.
		var axis: Vector3 = shot["axis"]
		at -= axis * maxf((at - (shot["c"] as Vector3)).dot(axis) + extent * fx.unit, 0.0)
	var tint: Color = shot["eng"]
	if shot["lk"] == "rockets":
		tint = tint.lerp(Color(0.30, 0.27, 0.25), 0.8)
	# The bake already extends behind its centre. Cancel BOOK.draw's forward placement offset.
	BOOK.draw(fx, shot["baked_wake"], at - dir * extent * 0.42, dir, time, extent, LIFE, tint, 0.65)
