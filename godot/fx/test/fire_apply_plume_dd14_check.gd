extends SceneTree

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const STATUS := preload("res://fx/fx_status_tick.gd")

# Godot 4.7.2, main b040081ef0, seed 4718 immediately before status_apply_cue.
const MAIN_STATE := {
	"sunward": 1803802333423325662,
	"hullbreakers": 1803802333423325662,
	"glasswrights": -4851054372046304256,
	"eclipse": -4851054372046304256,
	"chorus": -4851054372046304256,
	"meridian": -4851054372046304256,
}
# Hull length -> [B21A application extent, original tick extent]. Only length 2 needs the floor.
const SOOTY_EXTENTS := {2: [0.96875, 0.775], 3: [1.08, 0.775], 24: [4.6, 3.1], 90: [11.5, 7.75]}

class ErrorLog extends Logger:
	var errors: Array[String] = []
	var lock := Mutex.new()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String,
			_notify: bool, type: int, _traces: Array[ScriptBacktrace]) -> void:
		if type != ERROR_TYPE_WARNING:
			lock.lock()
			errors.append(rationale if rationale != "" else code)
			lock.unlock()


var stage: Node3D
var fx: FX
var failures := 0


func _init() -> void:
	GUARD.arm(self, "fire_apply_plume_dd14_check")
	_run.call_deferred()


func _reset(quality := "high") -> void:
	if is_instance_valid(stage):
		stage.free()
	stage = Node3D.new()
	root.add_child(stage)
	fx = FX.new()
	stage.add_child(fx)
	fx.manual = true
	fx.setup({"quality": quality, "shake": 0.0, "seed": 4718})


func _ship(faction: String, length: float):
	var body := Node3D.new()
	stage.add_child(body)
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(length, length / 5.0, length / 3.0)
	mesh.mesh = box
	body.add_child(mesh)
	var id := "%s_%d" % [faction, length]
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "meshes": [mesh]})
	return fx.ship(id)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


# Snapshot uniforms before the picture pool reuses the card for the next beat.
func _plumes() -> Array:
	fx.step(0.1)
	fx._run_later()
	var cards := []
	for mesh in stage.find_children("*", "MeshInstance3D", true, false):
		if mesh.is_visible_in_tree() and mesh.get_meta("combat_vfx_asset", "") == "heavy_hit_breach_plume":
			var mat := mesh.material_override as ShaderMaterial
			var card := {}
			for key in ["extent", "lifetime", "opacity", "intensity", "min_pixels", "tint"]:
				card[key] = mat.get_shader_parameter(key)
			cards.append(card)
	fx.step(2.0)
	return cards


func _apply(ship, kind: String) -> Array:
	fx.rng.seed = 4718
	STATUS.status_apply_cue(fx, ship, kind)
	_check(fx.rng.state == MAIN_STATE[ship.faction], "%s %s RNG drift: %d" % [ship.faction, kind, fx.rng.state])
	return _plumes()


func _case(faction: String, length: int) -> void:
	var ship = _ship(faction, length)
	var label := "%s L=%d" % [faction, length]
	var sooty := faction in ["sunward", "hullbreakers"]
	_check(is_equal_approx(ship.hull.L, length), label + " hull length")
	var applied := _apply(ship, "burning")
	var expected := 1 if sooty or faction == "meridian" else 0
	_check(applied.size() == expected, "%s expected %d application plume(s), got %d" % [label, expected, applied.size()])
	fx.tick(ship.id, "fire")
	var tick := _plumes()
	_check(tick.size() == int(sooty), "%s next tick plume count: %d" % [label, tick.size()])
	if applied.size() == 1 and expected == 1:
		var extent: float = SOOTY_EXTENTS[length][0] if sooty else 3.6
		_check(is_equal_approx(applied[0].extent, extent) and is_equal_approx(applied[0].lifetime, 1.25 if sooty else 1.15)
			and is_equal_approx(applied[0].opacity, 0.92 if sooty else 0.85), "%s application: %s" % [label, applied])
		if sooty and tick.size() == 1:
			_check(is_equal_approx(tick[0].extent, SOOTY_EXTENTS[length][1]), "%s tick: %s" % [label, tick])
			_check(applied[0].extent + 0.00001 >= 1.25 * tick[0].extent,
				"%s application %f too small for tick %f" % [label, applied[0].extent, tick[0].extent])
	_check(_apply(ship, "fire") == applied, label + " fire and burning differ")
	if sooty:
		STATUS.status_apply_cue(fx, ship, "pyre")
		_check(_plumes().size() == 1, label + " pyre lost its plume")


func _simultaneous() -> void:
	fx.reduce_flashing = true
	STATUS.status_apply_cue(fx, fx.ship("sunward_24"), "fire")
	STATUS.status_apply_cue(fx, fx.ship("hullbreakers_90"), "burning")
	var pair := _plumes()
	var sizes := []
	for card in pair:
		sizes.append(card.extent)
		_check(is_equal_approx(card.intensity, 0.69), "Reduce Flashing power")
	sizes.sort()
	_check(sizes.size() == 2 and is_equal_approx(sizes[0], 4.6) and is_equal_approx(sizes[1], 11.5),
		"simultaneous plume sizes: %s" % [sizes])


func _low() -> void:
	var log_errors := ErrorLog.new()
	OS.add_logger(log_errors)
	_reset("low")
	for faction in ["sunward", "hullbreakers", "meridian"]:
		var ship = _ship(faction, 24)
		STATUS.status_apply_cue(fx, ship, "fire")
		_check(fx.get_node_or_null("fx_tick_flame") != null and not fx._lev.is_empty(), faction + " Low flame and light")
		_check(_plumes().is_empty(), faction + " Low smoke")
	stage.free()
	OS.remove_logger(log_errors)
	_check(log_errors.errors.is_empty(), "Low errors: %s" % [log_errors.errors])


func _run() -> void:
	_reset()
	_check(fx.quality == "high", "high quality fixture")
	for faction in MAIN_STATE:
		if faction in ["sunward", "hullbreakers"]:
			for length in SOOTY_EXTENTS:
				_case(faction, length)
		else:
			_case(faction, 24)
	_simultaneous()
	_low()
	print("fire_apply_plume_dd14_check: %d failures" % failures)
	quit(1 if failures else 0)
