extends SceneTree
# Issue 4717 (R601), on the real camera rig, the real effect clock and the real death cards:
#   LENS   the far blur is off on every step while a death card plays, for all four kill kinds, and comes back after it.
#          The cards' margin covers the most real time that slow beats and hit pauses add to one card
#   HOLD   how a hold starts, adds up, ends and stays out of the way of cameras that cannot blur
#   CHORD  named left and right button orders: which left releases are clicks, and which button moves the camera
#   FUZZ   300 seeds of 200 random mouse events against a model that keeps a plain list, not flags
#   HOME   Home turns the short way round, also from a kill cut and from its flight back
# Run: godot --headless --path godot --script res://render/test/kill_cam_sharp_a4_check.gd
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")

const GUARD := preload("res://tools/ci/check_guard.gd")
const RIG := preload("res://render/camera_rig.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const CARDS := preload("res://fx/fx_death_vfx.gd")

# What the player should see, written out here instead of read from the rig.
const ZOOM_BLUR := 0.045      # the Cinema blur at camera 26
const BACK_WITHIN := 1.6      # real seconds from the last card's end to the full zoom blur
const EASE_STEP := 0.12       # the most of that blur one 60 fps frame may bring back
const FRAME := 1.0 / 60.0
const SEEDS := 300
const EVENTS := 200

var failures := 0
var sections := 0


func _init() -> void:
	GUARD.arm(self, "kill_cam_sharp_a4_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok:
		failures += 1


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	_lens()
	await _real_death()
	_holds()
	_chords()
	_fuzz()
	_home()
	_check(sections == 6, "all six sections ran to their end (%d)" % sections)
	FX.clear_static()
	await process_frame
	print("KILL_CAM_SHARP_A4 " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures else 0)


# ---------------------------------------------------------------- the lens

# A rig as the player has it at the closest zoom with Cinema on: the zoom's own blur is up.
func _rig(world: Node, zoom_blur := true) -> RIG:
	var cam := RIG.new()
	world.add_child(cam)
	cam.set_process(false)
	cam.input_enabled = false
	cam.cinema_zoom_dof = zoom_blur
	cam.r = 26.0
	cam.snap()
	cam._process(FRAME)
	return cam


func _effects(world: Node, cam: Camera3D) -> FX:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0, "unit": 1.0, "seed": 4717})
	return fx


func _blur(cam: Camera3D) -> float:
	var lens := cam.attributes as CameraAttributesPractical
	return lens.dof_blur_amount if lens != null and lens.dof_blur_far_enabled else 0.0


# Every death card on screen now, by the birth and life its own shader plays.
func _playing(node: Node, now: float) -> int:
	var n := 0
	if node is MeshInstance3D and node.has_meta("death_vfx_role") and node.is_visible_in_tree():
		var m := (node as MeshInstance3D).material_override as ShaderMaterial
		var born := float(m.get_shader_parameter("born"))
		if now >= born and now < born + float(m.get_shader_parameter("lifetime")):
			n += 1
	for child in node.get_children():
		n += _playing(child, now)
	return n


# Steps the effects, then the camera, as one battle frame does. Returns what the lens did against the cards.
func _watch(world: Node, fx: FX, cam: RIG, hz: float, seconds: float, at_frame := Callable()) -> Dictionary:
	var out := {"card_steps": 0, "blurred": 0, "last_card": 0.0, "back": INF, "jump": 0.0, "stretch": 0.0}
	var start: float = fx.now
	var was := _blur(cam)
	for i in int(seconds * hz):
		var t := (i + 1) / hz
		fx.step(1.0 / hz)
		if at_frame.is_valid():
			at_frame.call(t)
		cam._process(1.0 / hz)
		var blur := _blur(cam)
		if _playing(world, fx.now) > 0:
			out.card_steps += 1
			out.last_card = t
			out.stretch = t - (fx.now - start)
			out.back = INF
			if blur > 0.0:
				out.blurred += 1
		elif blur >= ZOOM_BLUR - 0.00001 and out.back == INF:
			out.back = t - out.last_card
		out.jump = maxf(out.jump, blur - was)
		was = blur
	return out


# One kill's cards: a Meridian split now, a seam of each card mode, a long Chorus rupture and a jet that waits its turn.
func _kill(fx: FX) -> void:
	var t: float = fx.now
	var p := Vector3(0, 4, 0)
	CARDS.emit_meridian_blast(fx, null, p, Vector3.RIGHT, t, 12.0, 80.0, 5.0, false)
	fx.later(t + 0.10, func(): CARDS.emit_seam_blast(fx, null, p, Vector3.UP, fx.now, "capital", 1.0, false, null, null,
		"seam_blast", 1, 0.62, 0.0, 1.0, "death_eclipse_void", 0.0, Color.WHITE))
	fx.later(t + 0.25, func(): CARDS.emit_chorus_rupture(fx, null, p, Vector3.UP, fx.now, 12.0))
	fx.later(t + 0.30, func(): CARDS.emit_chorus_ichor(fx, null, p, Vector3.UP, fx.now + 0.12, 9.0))


# The most real time the game can spend on those cards: two slow beats end to end, and a six frame stop every 0.3 s.
func _slow_down(fx: FX) -> void:
	var t: float = fx.now
	for k in 6:
		fx.hit_pause(t + 0.3 * k + 0.001, 6)
	for beat in 2:
		fx.later(t + 0.002 + 0.25 * beat, func(): fx.death_slowmo())


func _lens() -> void:
	print("-- LENS")
	var longest := 0.0
	for kind: String in ["single kill", "group kill", "Reduce Motion kill", "kill seen while zoomed in"]:
		for hz: float in [30.0, 60.0, 144.0]:
			var world := Node3D.new()
			root.add_child(world)
			var cam := _rig(world)
			var fx := _effects(world, cam)
			fx.now += FX.STAGE_CLOCK_SKIP   # a later battle on the same stage: the effect clock is far from zero
			var lens := cam.attributes
			var before := _blur(cam)
			var board := cam.cut_pose()
			var let_go := func(t: float) -> void:   # battle.gd _cine_release, while the cards still play
				if absf(t - 0.5) < 0.5 / hz:
					cam.set_close_dof(false, 0.0, true)
					cam.return_from_cut(board)
			if kind != "kill seen while zoomed in":
				cam.enter_cut(cam.impact_cut(Vector3(0, 4, 0), 24.0, true, [], kind == "Reduce Motion kill"), true)
			if kind == "single kill":
				cam.set_close_dof(true, 24.0)   # battle.gd asks for this one only
			_kill(fx)
			if kind == "Reduce Motion kill":
				fx.reduce_motion = true
			else:
				_slow_down(fx)
			var saw := _watch(world, fx, cam, hz, 5.5, let_go if kind != "kill seen while zoomed in" else Callable())
			longest = maxf(longest, saw.stretch)
			var label := "%s at %d fps" % [kind, hz]
			_check(is_equal_approx(before, ZOOM_BLUR) and saw.card_steps > hz and saw.blurred == 0,
				"%s: no blur on any of the %d steps with a death card up (%d blurred)" % [label, saw.card_steps, saw.blurred])
			_check(saw.back <= BACK_WITHIN and is_equal_approx(_blur(cam), ZOOM_BLUR) and cam.attributes == lens,
				"%s: the zoom blur is back %.2f s after the last card, on the same lens" % [label, saw.back])
			if hz >= 60.0:
				_check(saw.jump > 0.0 and saw.jump <= ZOOM_BLUR * EASE_STEP,
					"%s: and eases in, %.1f percent a frame at most" % [label, saw.jump / ZOOM_BLUR * 100.0])
			fx.release()
			world.free()
	_check(longest > 0.6, "control: the slow beats and hit pauses really stretched a whole kill (%.2f s, over all its cards)" % longest)
	_margin()
	sections += 1


# The longest card any death plays (0.90 s), with two slow beats end to end and the densest hit pauses, from every start.
func _margin() -> void:
	var fx := _effects(root, null)
	var worst := 0.0
	for hz: float in [30.0, 60.0, 144.0]:
		for lead: float in [0.0, 0.1, 0.2, 0.3, 0.45, 0.6]:
			fx.now += FX.STAGE_CLOCK_SKIP
			fx.hurry_death()   # full speed, nothing waiting
			fx.now += 3.1
			var start: float = fx.now
			for k in 4:
				fx.hit_pause(start + 0.3 * k + 0.001, 6)
			var beats := 0
			var real := 0.0
			while fx.now < start + 0.90:
				if beats < 2 and fx.now >= start + lead and fx._death_slow_left <= 0.0:
					fx.death_slowmo()
					beats += 1
				fx.step(1.0 / hz)
				real += 1.0 / hz
			worst = maxf(worst, real - 0.90)
	var margin := float((CARDS as GDScript).get_script_constant_map().get("SHARP_MARGIN_S", 0.0))
	_check(worst > 0.8 and worst + 0.05 <= margin, "the hold's %.2f s margin covers the %.2f s that beats and stops add to one card" % [margin, worst])
	fx.release()
	fx.free()


# A whole capital death through fx.death, with its own beat. A Chorus death is made of these cards alone.
func _real_death() -> void:
	print("-- LENS, a real death")
	var world := Node3D.new()
	root.add_child(world)
	var cam := _rig(world)
	var fx := _effects(world, cam)
	fx.kill_slowmo = true
	var hull := Node3D.new()
	world.add_child(hull)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(12, 3, 4)
	box.subdivide_width = 11
	box.subdivide_height = 2
	box.subdivide_depth = 3
	mi.mesh = box
	hull.add_child(mi)
	fx.add_ship("T", hull, {"faction": "chorus", "cls": "Battleship", "size": 1.6, "meshes": [mi], "flagship": false})
	var ship = fx.ship("T")
	DEATH.precompute(fx, ship)
	while not DEATH.finish_precompute(fx, ship):
		await process_frame
	fx.death("T", "blast")
	var slowed := [false]
	var saw := _watch(world, fx, cam, 30.0, 8.0, func(_t: float) -> void: slowed[0] = slowed[0] or fx._death_slow_left > 0.0)
	_check(slowed[0] and saw.card_steps > 60 and saw.blurred == 0,
		"a Chorus battleship's death stays sharp on all %d steps with a card up (%d blurred)" % [saw.card_steps, saw.blurred])
	_check(saw.back <= BACK_WITHIN, "and the zoom blur is back %.2f s after its last card" % saw.back)
	fx.release()
	world.free()
	sections += 1


func _holds() -> void:
	print("-- HOLD")
	var world := Node3D.new()
	root.add_child(world)
	var cam := _rig(world)
	var fx := _effects(world, cam)
	var p := Vector3(0, 4, 0)
	CARDS.emit_meridian_blast(fx, null, p, Vector3.RIGHT, fx.now, 12.0, 80.0, 5.0, false)
	_check(_blur(cam) == 0.0, "a card takes the blur off at once, not on the next frame")
	fx.step(FRAME)
	cam._process(FRAME)
	cam.set_close_dof(false)
	_check(_blur(cam) == 0.0, "leaving the battle is instant")
	cam._process(FRAME)
	_check(is_equal_approx(_blur(cam), ZOOM_BLUR), "and drops the hold, so the next battle starts with its own blur (%.4f)" % _blur(cam))

	# a long wait first, then a short card: the short one must not cut the long one off
	CARDS.emit_chorus_ichor(fx, null, p, Vector3.UP, fx.now + 1.4, 9.0)
	CARDS.emit_meridian_blast(fx, null, p, Vector3.RIGHT, fx.now, 12.0, 80.0, 5.0, false, null, 1.0, null, "meridian_pop", 0.1)
	var saw := _watch(world, fx, cam, 60.0, 5.0)
	_check(saw.last_card > 2.0 and saw.blurred == 0, "a short card never ends a longer card's hold (%d blurred)" % saw.blurred)

	# a new kill while the blur is on its way back
	CARDS.emit_meridian_blast(fx, null, p, Vector3.RIGHT, fx.now, 12.0, 80.0, 5.0, false)
	for i in 400:
		fx.step(FRAME)
		cam._process(FRAME)
		if _blur(cam) > ZOOM_BLUR * 0.3:
			break
	var part := _blur(cam)
	CARDS.emit_meridian_blast(fx, null, p, Vector3.RIGHT, fx.now, 12.0, 80.0, 5.0, false)
	_check(part > 0.0 and part < ZOOM_BLUR and _blur(cam) == 0.0, "a new kill during the return is sharp at once (from %.4f)" % part)

	# The cut stands on its own: it starts before the first card, and some hulls draw their main blast from layers/core.gd.
	cam.set_close_dof(false)
	cam._process(FRAME)
	var was := _blur(cam)
	cam.set_close_dof(true, 24.0)
	var most := _blur(cam)
	for i in 180:
		cam._process(FRAME)
		most = maxf(most, _blur(cam))
	cam.set_close_dof(false, 0.0, true)
	var frames := 0
	while _blur(cam) < ZOOM_BLUR - 0.00001 and frames < 200:
		cam._process(FRAME)
		frames += 1
	_check(is_equal_approx(was, ZOOM_BLUR) and most == 0.0 and frames >= 20 and frames <= 26,
		"a kill cut with no card up is sharp for all 3 s (%.4f at most), then the blur takes %.2f s to come back" % [most, frames * FRAME])

	cam.set_close_dof(false)
	for bad: float in [NAN, INF, -1.0, 0.0]:
		if cam.has_method("hold_lens_sharp"):
			cam.call("hold_lens_sharp", bad)
	cam._process(FRAME)
	_check(is_equal_approx(_blur(cam), ZOOM_BLUR), "a hold that is not a real length of time is ignored")

	# DoF off, the Low setting and Compatibility leave the rig without a lens. Nothing here may give it one.
	var plain := _rig(world, false)
	fx.camera = plain
	plain.set_close_dof(true, 24.0)
	CARDS.emit_meridian_blast(fx, null, p, Vector3.RIGHT, fx.now, 12.0, 80.0, 5.0, false)
	plain._process(FRAME)
	plain.set_close_dof(false, 0.0, true)
	plain._process(FRAME)
	_check(plain.attributes == null, "with the blur turned off, a kill never makes a lens")

	var bench := Camera3D.new()
	world.add_child(bench)
	var gone := Camera3D.new()
	var made := 0
	for other in [bench, null, gone]:
		fx.camera = other
		if other == gone:
			gone.free()
		if CARDS.emit_meridian_blast(fx, null, p, Vector3.RIGHT, fx.now, 12.0, 80.0, 5.0, false) != null:
			made += 1
	_check(made == 3 and bench.attributes == null, "a bench's plain camera, no camera and a freed one still get their cards")
	fx.camera = null
	fx.release()
	world.free()
	sections += 1


# ---------------------------------------------------------------- the mouse

func _button(rig: RIG, button: MouseButton, pressed: bool, at: Vector2) -> bool:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	e.position = at
	return rig.handle_input(e)


func _move(rig: RIG, at: Vector2, relative: Vector2, mask: int) -> bool:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.relative = relative
	e.button_mask = mask
	return rig.handle_input(e)


func _board_rig(height: int) -> RIG:
	var port := SubViewport.new()
	port.size = Vector2i(height * 16 / 9, height)
	root.add_child(port)
	var rig := RIG.new()
	port.add_child(rig)
	rig.set_process(false)
	return rig


# Plays a line of steps: L+ L- R+ R- press and release, L! a release that never arrives, m20 a 20 px move with the held
# buttons, off and on switch input, cancel and focus end the gesture. Returns the last left release's answer ("click" or
# "no click") and what the last move did ("pan", "orbit" or "still").
func _play(rig: RIG, line: String) -> Array:
	var at := Vector2(600, 400)
	var mask := 0
	var answer := ""
	var moved := ""
	rig.input_enabled = true
	rig.t = Vector3.ZERO
	for step in line.split(" "):
		match step:
			"L+":
				mask |= MOUSE_BUTTON_MASK_LEFT
				_button(rig, MOUSE_BUTTON_LEFT, true, at)
			"R+":
				mask |= MOUSE_BUTTON_MASK_RIGHT
				_button(rig, MOUSE_BUTTON_RIGHT, true, at)
			"L-":
				mask &= ~MOUSE_BUTTON_MASK_LEFT
				answer = "no click" if _button(rig, MOUSE_BUTTON_LEFT, false, at) else "click"
			"R-":
				mask &= ~MOUSE_BUTTON_MASK_RIGHT
				_button(rig, MOUSE_BUTTON_RIGHT, false, at)
			"L!":
				mask &= ~MOUSE_BUTTON_MASK_LEFT
			"off":
				rig.input_enabled = false
			"on":
				rig.input_enabled = true
			"cancel":
				rig.cancel_drag()
			"focus":
				rig.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
			_:
				var by := Vector2(step.substr(1).to_float(), 0)
				var was := [rig.t, rig.a]
				at += by
				_move(rig, at, by, mask)
				moved = "pan" if rig.t != was[0] else ("orbit" if rig.a != was[1] else "still")
	return [answer, moved]


func _chords() -> void:
	print("-- CHORD")
	var rig := _board_rig(1080)
	for row in [
		["L+ L-", "click", "", "a still press"],
		["L+ m20 L-", "no click", "pan", "a pan"],
		["L+ m20 R+ R- L-", "no click", "pan", "a pan, then a right press, right button up first"],
		["L+ m20 R+ L- R-", "no click", "pan", "a pan, then a right press, left button up first"],
		["L+ R+ R- L-", "no click", "", "a still press cut into by the right button, right up first"],
		["L+ R+ L- R-", "no click", "", "a still press cut into by the right button, left up first"],
		["L+ m20 R+ m20 R- L-", "no click", "orbit", "a pan that turns into an orbit"],
		["L+ m20 R+ R- m20", "", "pan", "the pan carries on once the right button is up"],
		["L+ m20 R+ L- m20", "no click", "orbit", "the orbit carries on once the left button is up"],
		["L+ m20 R+ L- R- m20", "no click", "still", "both up: a free pointer moves nothing"],
		["R+ L+ L- R-", "click", "", "a still left click while the right button is held"],
		["R+ m20 L+ L- m20", "click", "orbit", "the same inside an orbit, which carries on"],
		["L+ m20 R+ R- R- L-", "no click", "pan", "a right release seen twice"],
		["L+ cancel L-", "no click", "", "a cancelled press"],
		["L+ m20 focus L-", "no click", "pan", "a pan that lost the window"],
		["L+ m20 cancel m20", "", "still", "a cancelled pan stays ended while the button is held"],
		["L+ m20 off L-", "no click", "pan", "a pan let go while input is off"],
		["L+ off R+ L-", "no click", "", "a right press while input is off still cuts in"],
		["L+ m20 L! m0 L-", "no click", "still", "a release that shows up late"],
		["L+ m20 L! off L+ L-", "click", "pan", "a new press with input off drops the old press and its latch"],
		["L+ m20 L! L+ L-", "click", "pan", "a new press after a lost release is its own click"],
		["L+ m20 L- L+ L-", "click", "pan", "the click after a pan"],
	]:
		var got := _play(rig, row[0])
		_check(got[0] == row[1] and got[1] == row[2], "%s [%s]: %s" % [row[3], row[0], ", ".join(got.filter(func(s): return s != ""))])
		_play(rig, "cancel")
	rig.get_viewport().free()
	# A press may wander the same part of the screen at every size: 4 px at 720p, 6 at 1080p, 12 at 4K.
	for row in [[720, 3.8, 4.2], [1080, 5.8, 6.2], [1440, 7.8, 8.2], [2160, 11.8, 12.2]]:
		var sized := _board_rig(row[0])
		var still := _play(sized, "L+ m%.1f L-" % row[1])
		var pan := _play(sized, "L+ m%.1f R+ R- L-" % row[2])
		_check(still == ["click", "still"] and pan == ["no click", "pan"], "%dp: %.1f px is a click and %.1f px a pan" % row)
		sized.get_viewport().free()
	sections += 1


# The model. `story` is everything since the last left press, oldest first. It answers from the whole list each time and
# keeps no flag, so it cannot share a latch mistake with the rig.
func _is_click(story: Array, height: float) -> bool:
	if story.is_empty() or story[0].what != "left down" or not story[0].on:
		return true   # the camera never had this press
	for i in range(1, story.size()):
		var e: Dictionary = story[i]
		match e.what:
			"left up":
				return true
			"right down", "cancel":
				return false
			"move":
				if not e.mask & MOUSE_BUTTON_MASK_LEFT:
					return false
				if e.on and maxf(e.at.distance_to(story[0].at), e.by.length()) > height / 180.0:
					return false
	return true


func _fuzz() -> void:
	print("-- FUZZ")
	var rng := RandomNumberGenerator.new()
	var wrong := 0
	var first := ""
	var seen := {"click": 0, "no click": 0, "pan": 0, "orbit": 0, "still": 0, "passed on": 0}
	for seed_n in SEEDS:
		rng.seed = 4717000 + seed_n
		var height: int = [720, 1080, 1440, 2160][seed_n % 4]
		var rig := _board_rig(height)
		var px := height / 1080.0
		var at := Vector2(400, 300) * px
		var mask := 0            # what the player's fingers do
		var held: Array[int] = []   # what the camera can know is down, in the order it went down
		var story: Array = []
		var tail: Array[String] = []
		for n in EVENTS:
			var said := false
			var want := false
			var act := rng.randi_range(0, 99)
			var on: bool = rig.input_enabled
			var was := [rig.t, rig.a]
			var by := Vector2.ZERO
			var button := MOUSE_BUTTON_LEFT if rng.randi() % 2 == 0 else MOUSE_BUTTON_RIGHT
			var left := button == MOUSE_BUTTON_LEFT
			var bit := MOUSE_BUTTON_MASK_LEFT if left else MOUSE_BUTTON_MASK_RIGHT
			var note := ""
			if act < 44:   # a button changes, as the fingers allow
				if mask & bit:
					mask &= ~bit
					note = "%s up" % ("left" if left else "right")
				else:
					mask |= bit
					note = "%s down" % ("left" if left else "right")
			elif act < 48:   # the release goes missing
				mask &= ~bit
				note = "lost"
			elif act < 52:   # the same release arrives twice (_input, then _unhandled_input), or late
				note = "%s up" % ("left" if left else "right") if not mask & bit else "lost"
				mask &= ~bit
			elif act < 90:
				by = Vector2.from_angle(rng.randf() * TAU) * px * (rng.randf_range(0.2, 2.5) if rng.randi() % 3 else rng.randf_range(7.0, 40.0))
				note = "move"
			elif act < 93:   # the pointer jumps with no motion of its own
				at += Vector2(rng.randf_range(-30, 30), rng.randf_range(-30, 30)) * px
				note = "jump"
			elif act < 96:
				note = "cancel"
			else:
				rig.input_enabled = not on
				note = "input %s" % ("off" if on else "on")
			match note:
				"left down", "right down":
					if left:
						story.clear()
					held.erase(button)
					if on:
						held.append(button)
					story.append({"what": note, "at": at, "on": on})
					said = _button(rig, button, true, at)
				"left up", "right up":
					held.erase(button)
					want = left and not _is_click(story, height)
					story.append({"what": note})
					said = _button(rig, button, false, at)
					if left:
						seen["no click" if want else "click"] += 1
				"move":
					at += by
					story.append({"what": note, "at": at, "by": by, "mask": mask, "on": on})
					if not mask & MOUSE_BUTTON_MASK_LEFT:
						held.erase(MOUSE_BUTTON_LEFT)
					if not mask & MOUSE_BUTTON_MASK_RIGHT:
						held.erase(MOUSE_BUTTON_RIGHT)
					said = _move(rig, at, by, mask)
				"cancel":
					held.clear()
					story.append({"what": note})
					if rng.randi() % 2:
						rig.cancel_drag()
					else:
						rig.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
			var lead: int = held.back() if not held.is_empty() else 0
			var should := "still"
			if note == "move" and on and lead == MOUSE_BUTTON_RIGHT:
				should = "orbit"
			elif note == "move" and on and lead == MOUSE_BUTTON_LEFT and not _is_click(story, height):
				should = "pan"
			var did := "pan" if rig.t != was[0] else ("orbit" if rig.a != was[1] else "still")
			seen[did] += 1
			if held.size() == 1 and note.ends_with(" up"):
				seen["passed on"] += 1
			tail.append(note if note != "move" else "move %.1f" % by.length())
			var drag: int = {0: 0, MOUSE_BUTTON_LEFT: 1, MOUSE_BUTTON_RIGHT: 2}[lead]
			if said != want or did != should or rig._drag != drag:
				wrong += 1
				if first == "":
					first = "seed %d event %d at %dp: said %s want %s, did %s want %s, drag %d want %d, after: %s" % [seed_n, n, height,
						said, want, did, should, rig._drag, drag, ", ".join(tail.slice(-10))]
			rig.t = Vector3.ZERO   # far from the board's edge, where a pan would show nothing
		rig.get_viewport().free()
	_check(wrong == 0, "the rig and the model agree on all %d events%s" % [SEEDS * EVENTS, "" if wrong == 0 else ": %d wrong. First: %s" % [wrong, first]])
	_check(seen["click"] > 1000 and seen["no click"] > 1000 and seen["pan"] > 1000 and seen["orbit"] > 1000 and seen["passed on"] > 1000,
		"control: every answer came up often (%s)" % seen)
	sections += 1


# ---------------------------------------------------------------- Home

# How far the camera is from its Home heading, the short way.
func _off(cam: RIG) -> float:
	return absf(angle_difference(cam._ca, -PI / 2.0))


func _home() -> void:
	print("-- HOME")
	var world := Node3D.new()
	root.add_child(world)
	for turns: float in [0.0, 1.0, 2.5, -7.0, 0.3, -3.8]:
		var cam := _rig(world)
		cam.a = -PI / 2.0 + turns * TAU
		cam.snap()
		var short := _off(cam)
		var travel := 0.0
		cam.reset_view(true)
		for i in 240:
			var last: float = cam._ca
			cam._process(FRAME)
			travel += absf(cam._ca - last)
		_check(travel <= PI + 0.001 and absf(travel - short) < 0.001 and _off(cam) < 0.001 and absf(cam._cr - cam.home_r) < 0.01,
			"Home from %.1f turns away travels %.2f rad, the short way" % [turns, travel])
		cam.free()

	# Home during the flight back from a kill, and Home that itself lets the kill cut go (battle.gd _on_manual_camera).
	for how: String in ["0.2 s into the flight back", "0.5 s into the flight back", "with the kill cut still up"]:
		var cam := _rig(world)
		var board := {"a": 2.4 + TAU, "b": 0.6, "r": 90.0, "t": Vector3(60, 0, -40)}
		cam.enter_cut({"a": -0.4, "b": 1.1, "r": 40.0, "t": Vector3(-50, 3, 30)}, true)
		cam.snap()
		if how.begins_with("0"):
			cam.return_from_cut(board)
			for i in int(how.to_float() * 60.0):
				cam._process(FRAME)
		else:
			cam.manual_input.connect(func() -> void: cam.return_from_cut(board), CONNECT_ONE_SHOT)
		var goal := Vector3(cam.home.x, 0.0, cam.home.z)
		cam.reset_view(true)
		var worst := 0.0
		for i in 240:
			var left := [_off(cam), absf(cam._cr - cam.home_r), cam._ct.distance_to(goal)]
			var last := [cam._ca, cam._cr, cam._ct]
			cam._process(FRAME)
			if i < 60:   # each part moves by at most this share of what is left, so nothing jumps
				for part in [[absf(cam._ca - last[0]), left[0]], [absf(cam._cr - last[1]), left[1]], [cam._ct.distance_to(last[2]), left[2]]]:
					worst = maxf(worst, part[0] / maxf(part[1], 0.01))
		_check(worst <= 0.12 and _off(cam) < 0.001 and absf(cam._cr - cam.home_r) < 0.01 and cam._ct.distance_to(goal) < 0.01,
			"Home %s eases there with no jump (%.1f percent of the way in one frame at most)" % [how, worst * 100.0])
		cam.free()

	# Everything but the Home key still gets the plain heading.
	var plain := _rig(world)
	plain.a = 20.0
	plain.snap()
	plain.reset_view()
	_check(plain.a == -PI / 2.0, "a new battle's reset keeps the exact board heading")
	world.free()
	sections += 1
