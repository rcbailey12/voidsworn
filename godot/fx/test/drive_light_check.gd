extends SceneTree
# Issue 4999: exercise the real engine feed, source list and shared hull/rock/gas light pool.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const THRUST := preload("res://fx/thrust_profile.gd")
const FLEETS := ["sunward", "meridian", "hullbreakers", "glasswrights", "chorus", "eclipse"]
const DT := 1.0 / 60.0
var failures := 0


func _init() -> void:
	GUARD.arm(self, "drive_light_check")
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + what)


func _burn(fx: FX, faction: String) -> void:
	var ship := fx.ship(faction)
	var lamp: OmniLight3D = fx._lpool[0]
	fx.set_engine(faction, 2.0)
	fx.step(0.10)
	var rise := lamp.light_energy if lamp.visible else 0.0
	var start := lamp.position
	fx.light_moves_take()
	ship.root.position.x += 3.0
	fx.step(0.25)
	var peak := lamp.light_energy
	_check(fx.active_lights() == 1 and rise > 0.0 and peak > rise and peak < FX.FLASH_LIGHT * FX.LIGHT_K,
		faction + " one light swells below flash strength")
	_check(lamp.light_color.is_equal_approx(FX.FLOOK.engine(faction)) and lamp.omni_range >= 14.0 and lamp.omni_range <= 22.0,
		faction + " drive tint and reach")
	_check(lamp.position.x < ship.root.position.x - 6.0 and lamp.position.is_equal_approx(start + Vector3.RIGHT * 3.0)
		and fx.light_moves_take() <= 1, faction + " follows the stern once")
	fx.step(DT)
	_check(is_equal_approx(lamp.light_energy, peak) and fx._lsrc.size() == 1 and fx._lsrc[0].flick == 0.0,
		faction + " steady at full thrust")
	fx.reduce_flashing = true
	fx.step(DT)
	_check(lamp.visible and is_equal_approx(lamp.light_energy, peak * 0.45), faction + " calm intensity")
	fx.reduce_flashing = false
	var cool: float = THRUST.TABLE[faction]["cool_s"]
	fx.set_engine(faction, 0.06)   # brake into a bend, then relight before the glow fades
	fx.step(0.10)
	var previous := lamp.light_energy
	_check(lamp.visible and previous > 0.0 and previous < peak, faction + " cooling into bend")
	fx.set_engine(faction, 2.0)
	for frame in 20:
		fx.step(DT)
		var allowed := 0.0 if frame == 0 else peak * DT / cool + 1e-6
		_check(lamp.visible and lamp.light_energy >= previous - allowed, faction + " relight frame " + str(frame))
		previous = lamp.light_energy
	_check(is_equal_approx(previous, peak), faction + " back at full thrust")
	fx.set_engine(faction, 0.35)
	fx.step(0.25)
	_check(cool >= 0.35 and cool <= 0.50 and lamp.visible and lamp.light_energy < peak, faction + " cooling")
	fx.step(cool - 0.25 + 0.001)
	_check(fx._lsrc.is_empty() and fx.active_lights() == 0, faction + " source expired")
	var idle := fx.idle_light_steps
	fx.step(DT)
	_check(fx.idle_light_steps == idle + 1 and fx.light_moves_take() == 0, faction + " calm early exit")


func _run() -> void:
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "director": false, "seed": 4999})
	for faction: String in FLEETS:
		var body := Node3D.new()
		world.add_child(body)
		var hull := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(12, 3, 4)
		hull.mesh = box
		body.add_child(hull)
		fx.add_ship(faction, body, {"cls": "Cruiser", "faction": faction, "meshes": [hull],
			"cut_on_arrival": false, "shielded": false})
	fx.step(0.25)
	_check(fx.active_lights() == 0 and fx._lsrc.is_empty(), "parked pilot glow has no source")
	var state: int = fx.rng.state
	for faction: String in FLEETS:
		_burn(fx, faction)
	for faction: String in FLEETS:
		fx.set_engine(faction, 2.0)
	fx.step(0.25)
	_check(fx.rng.state == state, "drives leave the effects RNG untouched")
	_check(fx.active_lights() == 2 and fx._lsrc.size() == 2, "six burns share two slots")
	var first := fx.ship(FLEETS[0])
	var old: WeakRef = weakref(first._eng_node)
	first._build_engines(fx)
	fx.step(DT)
	_check(fx._lsrc.size() == 2 and fx._lsrc[0].node == first._eng_node, "rebuilt bells keep one source")
	fx.set_engine(first.id, 0.35)
	fx.set_engine(FLEETS[1], 0.35)
	fx.step(0.10)
	_check(fx.active_lights() == 2 and fx._lsrc.size() == 2 and fx._lsrc[0].node == first._eng_node,
		"two cooling drives still count toward the cap")
	fx.remove_ship(first.id)
	fx.step(DT)
	_check(fx.active_lights() == 2 and fx._lsrc.size() == 2, "another burn takes the released slot")
	fx.quality = "low"
	fx.step(DT)
	_check(fx.active_lights() == 0 and fx._lsrc.is_empty(), "Low skips active and waiting burns")
	var light: WeakRef = weakref(fx._lpool[0])
	fx.release()
	world.queue_free()
	await process_frame
	await process_frame
	FX.clear_static()
	_check(old.get_ref() == null and light.get_ref() == null and
		int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) <= orphans, "no orphan engine or light")
	print("DRIVE_LIGHT %d failures" % failures)
	quit(0 if failures == 0 else 1)
