extends SceneTree

const FX := preload("res://fx/fx.gd")
const SPECIAL := preload("res://fx/fx_special.gd")
const SH := preload("res://fx/fx_shaders.gd")

var fx: FX
var bad := 0
var transfers := 0


func _init() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		bad += 1
		printerr("FAIL Build D: " + message)


func _fixture(id: String, faction: String, at: Vector3, wing := false) -> Node3D:
	var view := Node3D.new()
	view.position = at
	var pivot := Node3D.new()
	pivot.name = "hull_pivot"
	view.add_child(pivot)
	var part := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(14.0, 2.8, 6.0)
	part.mesh = box
	pivot.add_child(part)
	for point in [["hp_core", Vector3.ZERO], ["hp_bay_0", Vector3(2.0, 1.4, -1.7)], ["hp_eng_0", Vector3(-7.0, 0.0, 0.0)]]:
		var hp := Node3D.new()
		hp.name = point[0]
		hp.position = point[1]
		pivot.add_child(hp)
	root.add_child(view)
	fx.add_ship(id, view, {"faction": faction, "cls": "Squadron" if wing else "Cruiser", "shielded": false})
	return view


func _step_to(at: float) -> void:
	while fx.now < at - 0.00001:
		fx.step(minf(at - fx.now, 1.0 / 60.0))


func _count(key: String) -> int:
	return fx.pools[key].emitted if fx.pools.has(key) else 0


# Issue 4197: what is on screen from the baked atlases, by kind.
func _baked() -> Dictionary:
	var kinds := {}
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if not mi.visible:
			continue
		for row in [mi.get_meta("lw_kind", ""), mi.get_meta("combat_vfx_asset", ""), mi.get_meta("fx_picture_kind", ""),
				str(mi.get_meta("pic_key", "")).trim_prefix("wgas|")]:
			if not str(row).is_empty():
				kinds[str(row)] = int(kinds.get(str(row), 0)) + 1
	return kinds


func _nova() -> void:
	var source := _fixture("nova", "sunward", Vector3(-34.0, 0.0, 0.0))
	var target := Vector3(34.0, 2.0, 0.0)
	var signatures: Array = []
	_check(fx.nova_look == SPECIAL.NOVA_DEFAULT and SPECIAL.NOVA_DEFAULT == "ember_hammer", "Ember Hammer is the live Nova (issue 4197)")
	for style in SPECIAL.NOVA_STYLES:
		fx.nova_look = style
		fx.spr_kinds = {}
		var t: float = fx.now
		var rings := _count("rng")
		var sticks := _count("stk")
		var smoke := _count("smk")
		var lenses := _count("dst")
		var at := fx.nova("nova", target, 0.60)
		_check(is_equal_approx(at, t + (SPECIAL.NOVA_CHARGE + SPECIAL.NOVA_FLIGHT) * 0.60), style + " shares battle timing")
		var warm = fx.spr_kinds.duplicate()
		_step_to(t + SPECIAL.NOVA_CHARGE * 0.60 * 0.6)
		var charge := _baked()
		_step_to(at - 0.012)
		_check(not _baked().has("nova_core"), style + " core does not start before impact")
		var seen := _baked()
		_step_to(at + 0.015)
		var landed := _baked()
		_step_to(at + 0.05)   # the break hoop opens 0.02 s after the core
		var hoop := _baked()
		# issue 4197: the legacy ring, orb and flat circle are gone, and both looks are baked pieces only
		_check(warm.is_empty() and fx.spr_kinds.is_empty() and _count("rng") == rings and _count("stk") == sticks and _count("smk") == smoke,
			style + " draws no code-drawn ring, sprite, streak or smoke")
		_check(charge.has("lw_muzzle_gather_lance") and charge.has("lw_muzzle_heat") and seen.has("wpn_trail_exhaust_plume")
			and seen.has("lw_muzzle_core_lance" if style == "crown_lance" else "lw_muzzle_pop"), style + " has charge and its own shell")
		_check(landed.has("nova_core") and hoop.has("lw_shield_break_ring"), style + " has a live baked hot core in its own pool and a baked break hoop")
		if fx.pools.has("dst"):
			_check(_count("dst") > lenses + 1, style + " lenses both the shell and the impact")
		signatures.append([charge.has("lw_muzzle_ring"), seen.has("lw_muzzle_core_lance")])
		_check(source.position == Vector3(-34.0, 0.0, 0.0), "Nova recoil never moves the board root")
		_step_to(at + 1.7)
	_check(signatures.size() == 2 and signatures[0] != signatures[1], "Nova options differ in more than title")
	_check(fx.flash_log.is_empty(), "reduced flashing books no Nova flash")


func _warp() -> void:
	var old := Vector3(20.0, 0.0, 0.0)
	var next := Vector3(35.0, 0.0, 10.0)
	var view := _fixture("warp", "glasswrights", old)
	var hull := view.get_node("hull_pivot") as Node3D
	var t: float = fx.now
	var rift_rings := _count("rng")   # issue 4212: from here to the warp-out every rift is baked, with no drawn ring
	var at := fx.rift_in("warp", 1.0, 0.10)
	_check(not hull.visible and view.position == old, "reinforcement hides its hull before the first draw")
	_step_to(t + 0.42)
	_check(not hull.visible, "rift opens before the reinforcement enters")
	var tear := _baked()
	_check(tear.has("lw_shield_break_ring") and tear.has("lw_muzzle_ring"), "the arrival rift tears as the baked break and muzzle hoops (issue 4212)")
	_step_to(t + 0.58)
	_check(hull.visible and hull.scale.z < 0.95 and hull.position.x < 0.0, "arriving hull slides and resolves")
	_step_to(at + 0.001)
	_check(hull.visible and hull.scale.is_equal_approx(Vector3.ONE) and hull.position.is_zero_approx(), "arrival restores pose")

	var ship := fx.ship("warp")
	var trail: Dictionary = ship._trails[0]
	var hist: Array = trail["hist"]
	var ribbon := trail["mi"] as MeshInstance3D
	# Lay a real world-space trail, then stop while it is still visible.
	for i in 4:
		view.position.x += 2.0
		fx.step(0.06)
	_step_to(fx.now + 0.42)
	var launch := view.position
	_check(hist.size() >= 2 and ribbon.visible and ship._moving == 0.0, "ordinary movement leaves a cooling trail")
	var before := hist.duplicate()
	ship.sick_nozzle = 0
	var cough_before: float = ship._cough_next
	t = fx.now
	at = fx.fold("warp", 1.0, func blink_position() -> void:
		transfers += 1
		view.position = next)
	var ghost := fx.get_node_or_null("fx_warp_echo") as Node3D
	_check(ghost != null and ghost.get_child_count() == 1, "Blink snapshots the hull, not a sprite dot")
	_check(view.position == launch, "Blink does not pre-snap on the ability cue")
	_step_to(t + 0.20)
	_check(hist.all(func(sample: Array) -> bool: return before.has(sample)), "departure pose does not lay new exhaust")
	_step_to(t + 0.26)
	_check(view.position == next and transfers == 1 and hull.scale.z < 0.95, "Blink snaps exactly once between rifts")
	_check(hist.is_empty() and not ribbon.visible, "Blink clears and hides the old trail at the snap")
	_check(ship._last_pos == view.global_position and ship._moving == 0.0 and ship._cough_next == cough_before,
		"Blink records the new position without thrust or a damaged nozzle cough")
	_step_to(at - 0.01)
	_check(hist.is_empty(), "reveal pose does not lay new exhaust")
	_step_to(at + 0.001)
	_check(hull.scale.is_equal_approx(Vector3.ONE) and ghost.is_queued_for_deletion(), "Blink restores pose and frees the echo")
	_check(hist.size() == 1 and not ribbon.visible, "trail sampling restarts at the destination without a bridge")
	for i in 3:
		view.position.x += 2.0
		fx.step(0.06)
	_check(hist.size() >= 2 and ribbon.visible and ship._moving > 0.0 and ship._cough_next > cough_before,
		"normal movement after Blink still builds a trail and triggers the damaged nozzle cough")
	next = view.position

	var risen := _fixture("risen", "eclipse", old)
	var rp := risen.get_node("hull_pivot") as Node3D
	at = fx.rift_in("risen", 1.0, 0.0, true)
	_check(not rp.visible, "Risen shares the arrival kit")
	_step_to(at + 0.001)
	_check(rp.visible, "Risen restores the rebuilt hull")
	fx.reduce_motion = true
	t = fx.now
	at = fx.fold("risen")
	_step_to(t + 0.12)
	_check(rp.scale == Vector3.ONE and risen.position == old, "Reduced Motion Phase does not stretch or move the hull")
	_step_to(at + 0.001)
	_check(rp.visible and risen.position == old, "Phase returns to the same hex")
	fx.reduce_motion = false
	var gone := fx.jump_out("warp")
	_step_to(gone - 0.08)
	_check(hull.visible and hull.scale.z < 0.95 and view.position == next, "warp-out spools then stretches without moving the hex")
	_step_to(gone + 0.001)
	_check(not (hull.get_child(0) as MeshInstance3D).visible and fx.ship("warp") == null, "warp-out hides and retires the hull only when the wake is left behind")
	_check(_count("rng") == rift_rings, "arrival, Blink, Phase and warp-out rifts draw no flat ring (issue 4212)")

	var cancelled := _fixture("cancelled", "sunward", old)
	at = fx.fold("cancelled", 1.0, func unexpected() -> void: transfers += 100)
	fx.remove_ship("cancelled")
	_step_to(at + 0.001)
	_check(transfers == 1 and (cancelled.get_node("hull_pivot") as Node3D).visible, "removing a folding ship cancels its snap and resets the pose")


func _pulses_and_bay() -> void:
	var seen := {}
	for f in FX.FLOOK.table():
		var id := "pulse_" + str(f)
		_fixture(id, f, Vector3.ZERO)
		var row: Dictionary = FX.FLOOK.of(f)
		var shape: int = SPECIAL.RIFT_SHAPES.get(row.get("rift_shape"), -1)
		_check(shape >= 0 and shape not in [FX.RingKind.DEATH_FRONT, SH.RING_HARMONIC] and not seen.has(shape), str(f) + " has its own named shape")
		seen[shape] = true
		# issue 4197: one compact baked hoop on the plating, in the faction's weapon colour, replaced the flat drawn waves
		var ring := _count("rng")
		var rider: Node3D = fx.ship(id)._dmg_root
		fx.ability(id)
		fx.step(0.05)
		var hoops := rider.get_children().filter(func(n: Node) -> bool: return n.get_meta("lw_kind", "") == "lw_muzzle_ring" and n.visible)
		var c: Color = row["weapon"]
		_check(hoops.size() == 1 and (hoops[0].material_override.get_shader_parameter("weapon_tint") as Vector3).is_equal_approx(Vector3(c.r, c.g, c.b)),
			str(f) + " pulse draws one baked hoop in its own colour")
		fx.command(id)
		fx.step(0.05)
		_check(rider.get_children().any(func(n: Node) -> bool: return n.get_meta("lw_kind", "") == "lw_shield_break_ring" and n.visible),
			str(f) + " command opens the larger break hoop")
		_check(_count("rng") == ring, str(f) + " ability and command draw no flat ring")
		fx.step(0.02)

	_fixture("bay", "chorus", Vector3.ZERO)
	_fixture("wing", "chorus", Vector3(10.0, 3.0, -8.0), true)
	var ring := _count("rng")
	var rail := _count("stk")
	var lens := _count("rib")
	var mist := _count("smk")
	fx.spr_kinds = {}
	var launch_at: float = fx.now
	fx.launch("bay", "wing")
	fx.now = launch_at + 0.18
	fx._run_later()
	_check(_count("rng") == ring + 1 and _count("stk") == rail + 2 and _count("rib") == lens + 1,
		"bay has mouth, paired rails and a directional wash")
	_check(_count("smk") == mist + 2 and int(fx.spr_kinds.get(20, 0)) == 2, "Chorus bay uses organic vapor")
	var packed: PackedFloat32Array = fx.pools["rng"].pending
	_check(Vector3(packed[4], packed[5], packed[6]).is_equal_approx(Vector3(2.0, 1.4, -1.7)), "bay starts on its authored mouth")
	_step_to(launch_at + 2.0)
	_check(int(fx.spr_kinds.get(18, 0)) >= 6, "Chorus bay plays six ignition beats")


func _run() -> void:
	fx = FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "reduce_flashing": true})
	_nova()
	_warp()
	_pulses_and_bay()
	print("Build D: ", "PASS" if bad == 0 else "%d failure(s)" % bad)
	quit(0 if bad == 0 else 1)
