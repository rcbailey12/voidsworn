extends SceneTree
# godot --headless --path godot --script res://fx/test/death_beats_and_cam_feel_burn5_check.gd
# Issue 4558 (Refs 4366): seven camera, death and shader faults, each on the path the game plays.
# 1. The spinal cannon's blast stops the clock four frames through the shared gate, punches 1.5 percent and shakes harder
#    than a torpedo. Reduce flashing halves it, reduce motion and shake off take the camera out of it.
# 2. The kill camera is close on every small hull by its break. Bigger hulls, reduce motion and the glide keep the old ease.
# 3. The Hullbreaker cables snap with one small punch and shake. A joint that never held a cable has none.
# 4. The Eclipse implosion closes on the hard core flash of a real cruiser and capital death. The small pop keeps its time.
# 5. The rig has one shake, the one the effects write.
# 6. The Chorus chip and all its wet surfaces take no gas fog (RULEBOOK 10.4).
# 7. The rock shader has no glint left, and scattered debris still gets its own copy of the rock finish.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")
const SPECIAL := preload("res://fx/fx_special.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const RIG := preload("res://render/camera_rig.gd")
const HT := preload("res://render/hull_table.gd")
const ROCKS := preload("res://world/world_rocks.gd")
const LIVING := preload("res://world/world_living.gd")
const DT := 1.0 / 60.0
const TORPEDO_SHAKE := 0.4
const TORPEDO_PUNCH := 0.012
const BOARD_R := 170.0
const KILL_AFTER := 0.35   # battle.gd KILL_AFTER: how long the camera stays once a small hull has broken
var failures := 0


# The real fx layer, with every stop, punch and shake order written down.
class RecFX extends "res://fx/fx.gd":
	var stops: Array = []
	var punches: Array = []
	var shakes: Array = []
	func hit_pause(t: float, frames: int) -> void:
		stops.append([t, frames])
		super.hit_pause(t, frames)
	func punch(t: float, amount: float, pos := Vector3.INF) -> void:
		punches.append([t, amount])
		super.punch(t, amount, pos)
	func shake(t: float, amount: float, pos: Vector3) -> void:
		shakes.append([t, amount])
		super.shake(t, amount, pos)


func _init() -> void:
	GUARD.arm(self, "death_beats_and_cam_feel_burn5_check", 90.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _run() -> void:
	_nova()
	_kill_ease()
	_chain_snap()
	for cls in ["Cruiser", "Battleship"]:
		await _implosion(cls)
	_small_pop()
	_one_shake()
	_wet_fog()
	_rocks()
	FX.clear_static()
	print("DEATH_BEATS_CAM_FEEL_BURN5 %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)


func _fx(opts := {}) -> RecFX:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 90, 90)
	var fx := RecFX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "camera": cam, "shake": opts.get("shake", 1.0), "reduce_flashing": opts.get("flashing", false), "seed": 4558})
	fx.reduce_motion = opts.get("motion", false)
	return fx


func _drop(fx: RecFX) -> void:
	var world := fx.get_parent()
	fx.release()
	world.free()


func _ship(fx: RecFX, id: String, faction: String, cls := "Cruiser"):
	var body := Node3D.new()
	fx.get_parent().add_child(body)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 4, 6)
	box.subdivide_width = 19
	box.subdivide_height = 3
	box.subdivide_depth = 5
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": cls, "size": 0.8, "meshes": [mi]})
	return fx.ship(id)


func _step_to(fx: RecFX, until: float) -> void:
	while fx.now < until:
		fx.step(DT)


# ---------------------------------------------------------------- 1

# One real nova, from its charge to 0.7 s past its blast. `stopped_at` closes the gate that long before it lands.
func _fire_nova(opts := {}, stopped_at := -1.0) -> Dictionary:
	var fx := _fx(opts)
	_ship(fx, "a", "sunward")
	var state: int = fx.rng.state
	var lands: float = fx.nova("a", Vector3(60, 2, 0))
	_step_to(fx, lands - 0.02)
	var early: bool = not (fx.stops.is_empty() and fx.punches.is_empty() and fx.shakes.is_empty())
	if stopped_at >= 0.0:
		fx.dstate["pen_stop_at"] = lands - stopped_at
	var peak := 0.0
	var moved := 0.0
	var slow := 1.0
	while fx.now < lands + 0.7:
		fx.step(DT)
		peak = maxf(peak, fx.punch_now())
		moved = maxf(moved, fx.shake_offset().length())
		slow = minf(slow, fx.dt / DT)
	var out := {"stops": fx.stops, "punches": fx.punches, "shakes": fx.shakes, "peak": peak, "moved": moved, "slow": slow,
		"lands": lands, "early": early, "rng": fx.rng.state == state}
	_drop(fx)
	return out


func _nova() -> void:
	print("-- 1 spinal cannon blast")
	var full := _fire_nova()
	var at: float = full["lands"]
	_check(full["stops"].size() == 1 and full["stops"][0][1] == 4 and is_equal_approx(full["stops"][0][0], at) and full["slow"] < 0.1,
		"the blast stops the clock four frames as it lands (%s, clock down to %.2f)" % [str(full["stops"]), full["slow"]])
	_check(full["punches"].size() == 1 and is_equal_approx(full["punches"][0][1], 0.015) and full["punches"][0][1] > TORPEDO_PUNCH
		and is_equal_approx(full["punches"][0][0], at) and full["peak"] > 0.0, "it punches the view 1.5 percent, more than a torpedo (%s)" % str(full["punches"]))
	_check(full["shakes"].size() == 1 and full["shakes"][0][1] > TORPEDO_SHAKE and full["shakes"][0][1] <= 0.6 and full["moved"] > 0.0,
		"it shakes harder than a torpedo (%s)" % str(full["shakes"]))
	_check(not full["early"], "nothing kicks while it charges and flies")
	_check(full["rng"], "the effect stream is left where it was")
	var shut := _fire_nova({}, 0.1)
	_check(shut["stops"].is_empty() and shut["punches"].size() == 1 and shut["shakes"].size() == 1,
		"a stop 0.1 s earlier holds the shared gate: no second stop, the punch and shake stay (%s)" % str(shut["stops"]))
	var calm := _fire_nova({"flashing": true})
	_check(full["peak"] > 0.0 and absf(calm["peak"] / maxf(full["peak"], 1e-6) - 0.5) < 0.02 and calm["moved"] < full["moved"],
		"reduce flashing halves it (punch %.4f against %.4f)" % [calm["peak"], full["peak"]])
	var still := _fire_nova({"motion": true})
	_check(still["peak"] == 0.0 and still["moved"] == 0.0 and still["stops"].size() == 1, "reduce motion keeps the stop and moves the camera not at all")
	var off := _fire_nova({"shake": 0.0})
	_check(off["peak"] == 0.0 and off["moved"] == 0.0 and off["stops"].size() == 1, "shake off keeps the stop and moves the camera not at all")


# ---------------------------------------------------------------- 2

func _rig() -> Camera3D:
	var view := SubViewport.new()
	view.size = Vector2i(1920, 1080)
	root.add_child(view)
	var cam := RIG.new()
	view.add_child(cam)
	cam.set_process(false)
	cam.input_enabled = false
	cam.snap()
	return cam


# A held kill cut from the board camera on one hull: its target radius and the radius drawn `seconds` later.
func _fly(cam: Camera3D, length: float, capital: bool, calm: bool, seconds: float) -> Array:
	cam.r = BOARD_R
	cam.t = Vector3.ZERO
	cam.snap()
	var pose: Dictionary = cam.impact_cut(Vector3(20, 0, -10), length, capital, [], calm)
	cam.enter_cut(pose, true)
	for i in roundi(seconds / DT):
		cam._process(DT)
	return [float(pose["r"]), cam.eased_radius()]


# Where the old single ease would have the camera by then.
func _old_ease(target: float, seconds: float) -> float:
	return target + (BOARD_R - target) * exp(-1.7 * roundi(seconds / DT) * DT)


func _kill_ease() -> void:
	print("-- 2 kill camera ease")
	var cam := _rig()
	var small := 0
	for cls: String in HT.CLS_LEN:
		if cls == "Squadron":
			continue   # a wing never gets the kill camera
		var length := HT.drawn_length("", cls)
		var band := HT.fx_band(cls)
		if band == "small":
			small += 1
			var tl := DEATH.DeathTimeline.new(false, 1, "destroyer" if cls == "Destroyer" else "small")
			var got := _fly(cam, length, false, false, tl.cut)
			_check(got[1] <= got[0] * 1.1, "%s: at its break (%.2f s) the camera is at %.1f of %.1f (the old ease: %.1f)"
				% [cls, tl.cut, got[1], got[0], _old_ease(got[0], tl.cut)])
			var wet := DEATH.DeathTimeline.new(false, 1, "small", "blast", true)
			got = _fly(cam, length, false, false, wet.cut + KILL_AFTER)
			_check(got[1] <= got[0] * 1.2, "%s, Chorus: it arrives before the camera leaves at %.2f s (%.1f of %.1f)"
				% [cls, wet.cut + KILL_AFTER, got[1], got[0]])
			got = _fly(cam, length, false, true, 0.5)
			_check(absf(got[1] - _old_ease(got[0], 0.5)) < 0.05, "%s: reduce motion keeps the gentle ease (%.1f)" % [cls, got[1]])
		else:
			var got := _fly(cam, length, band == "capital", false, 0.5)
			_check(absf(got[1] - _old_ease(got[0], 0.5)) < 0.05, "%s keeps its slow ease (%.1f at 0.5 s)" % [cls, got[1]])
			if band == "cruiser":
				got = _fly(cam, length, true, false, 0.5)
				_check(absf(got[1] - _old_ease(got[0], 0.5)) < 0.05, "%s flagship keeps its slow ease (%.1f at 0.5 s)" % [cls, got[1]])
	_check(small == 3, "transports, frigates and destroyers were all flown (%d)" % small)
	# the next glide is not a kill cut: it must not inherit the last one's speed
	_fly(cam, HT.drawn_length("", "Frigate"), false, false, 0.2)
	cam.r = BOARD_R
	cam.t = Vector3.ZERO
	cam.snap()
	cam.glide(Vector3(60, 0, 0))
	for i in 30:
		cam._process(DT)
	_check(absf(cam.applied_pose()["t"].x - 60.0 * (1.0 - exp(-1.7 * 0.5))) < 0.05, "a glide after a small kill keeps its own pace (%.1f of 60)" % cam.applied_pose()["t"].x)
	cam.get_parent().free()


# ---------------------------------------------------------------- 3

# Two stand-in wreck pieces whose torn faces look at each other across `gap`, as in death_authored_3887_check.
func _pieces(world: Node3D, gap: float) -> Array:
	var out: Array = []
	for side in [-1.0, 1.0]:
		var nd := Node3D.new()
		world.add_child(nd)
		nd.position = Vector3(side * (gap * 0.5 + 5.0), 0, 0)
		var sites := PackedVector3Array()
		for k in 6:
			sites.append(Vector3(-side * 5.0, 0.4 * (k % 2), 0.6 * (k - 2.5)))
		nd.set_meta("face_sites", sites)
		nd.set_meta("arc_sites", sites)
		nd.set_meta("tear_site", Vector3(-side * 5.0, 0, 0))
		nd.set_meta("tear_n", Vector3(-side, 0, 0))
		nd.set_meta("piece_cen", Vector3.ZERO)
		out.append(nd)
	return out


# The whole tether beat on two pieces `share` of the cable cap apart, to a second past the split.
func _tether(share: float, opts := {}) -> Dictionary:
	var fx := _fx(opts)
	var s = _ship(fx, "t", "hullbreakers")
	var tl := DEATH.DeathTimeline.new(true, 1, "cruiser")
	s.set_meta("death_timeline", tl)
	var nodes := _pieces(fx.get_parent(), BEATS.cable_cap(s) * share)
	var split: float = fx.now
	BEATS._tether(fx, s, {}, nodes, split)
	var peak := 0.0
	var moved := 0.0
	while fx.now < split + 1.0:
		fx.step(DT)
		peak = maxf(peak, fx.punch_now())
		moved = maxf(moved, fx.shake_offset().length())
	var tether: Dictionary = s.get_meta("death_tether", {"sockets": []})
	var out := {"punches": fx.punches, "shakes": fx.shakes, "peak": peak, "moved": moved, "stops": fx.stops, "split": split,
		"snap": float(tether.get("snap_at", -1.0)), "due": split + tl.core_delay + BEATS.CABLE_HOLD, "why": str(tether.get("why", "")), "held": (tether["sockets"] as Array).size()}
	_drop(fx)
	return out


func _chain_snap() -> void:
	print("-- 3 Hullbreaker chain snap")
	var held := _tether(0.3)
	_check(held["held"] == 2 and held["why"] == "planned" and absf(held["snap"] - held["due"]) <= DT,
		"two cables hold, then snap as planned, %.2f s past the split" % (held["snap"] - held["split"]))
	_check(held["punches"].size() == 1 and is_equal_approx(held["punches"][0][1], 0.004) and is_equal_approx(held["punches"][0][0], held["snap"])
		and held["peak"] > 0.0, "the snap punches the view once, 0.4 percent (%s)" % str(held["punches"]))
	_check(held["shakes"].size() == 1 and held["shakes"][0][1] > 0.0 and held["shakes"][0][1] <= 0.2 and is_equal_approx(held["shakes"][0][0], held["snap"]),
		"and shakes it once, lightly (%s)" % str(held["shakes"]))
	_check(held["stops"].is_empty(), "it does not stop the clock")
	var wide := _tether(2.5)
	_check(wide["held"] == 0 and wide["why"] == "cap" and wide["punches"].is_empty() and wide["shakes"].is_empty(),
		"a joint too wide to ever hold a cable has no second jolt (%s)" % str(wide["punches"]))
	var still := _tether(0.3, {"motion": true})
	_check(still["why"] == "planned" and still["peak"] == 0.0 and still["moved"] == 0.0, "reduce motion takes the jolt out")
	var off := _tether(0.3, {"shake": 0.0})
	_check(off["why"] == "planned" and off["peak"] == 0.0 and off["moved"] == 0.0, "shake off takes the jolt out")


# ---------------------------------------------------------------- 4

func _motes(fx: RecFX) -> Array:
	return (fx.dstate["death_pieces"] as Array).filter(func(r): return r["role"] == "implode")


# The implosion's own soft core body, by its beat: when it is born.
func _body_births(fx: RecFX) -> Array:
	return fx.get_children().filter(func(n): return is_equal_approx(float(n.get_meta("death_core_beat", 0.0)), 0.14)) \
		.map(func(n): return float(((n as MeshInstance3D).material_override as ShaderMaterial).get_shader_parameter("born")))


# A real Eclipse death, cut and all, up to its core flash.
func _implosion(cls: String) -> void:
	print("-- 4 Eclipse implosion, %s" % cls)
	var fx := _fx()
	fx.dstate["wreck_fate_force"] = "hulk"
	var s = _ship(fx, "e", "eclipse", cls)
	var t0 := Time.get_ticks_msec()
	while not (s.get_meta("cut_job", {}) as Dictionary).get("built", false) and Time.get_ticks_msec() - t0 < 30000:
		fx.step(DT)
		await process_frame
	fx.dstate["death_pieces"] = []
	fx.death("e", "blast")
	var split := -1.0
	for i in 400:
		fx.step(DT)
		if split < 0.0 and not _motes(fx).is_empty():
			split = fx.now
		if split >= 0.0 and not s.death_core_pending:
			break
		await process_frame
	var core: float = fx.death_core_at("e")
	var motes := _motes(fx)
	_check(motes.size() == BEATS.MOTES and split >= 0.0 and core > split, "%s: ten motes fall in and the core goes off (split %.2f, core %.2f)" % [cls, split, core])
	if motes.is_empty():
		_drop(fx)
		return
	var from: float = motes[0]["at"]
	var close: float = from + float(motes[0]["life"])
	_check(motes.all(func(r): return is_equal_approx(r["at"], from)) and absf(from - split) <= DT, "%s: they start on the split (%.3f s after it)" % [cls, from - split])
	_check(absf(close - core) <= 2.0 * DT, "%s: they close on the hard core flash (%.3f s from it)" % [cls, close - core])
	var births := _body_births(fx)
	_check(births.size() == 1 and births[0] > from and births[0] <= core + DT, "%s: the soft core body opens as they close, not after the flash (%s)"
		% [cls, str(births.map(func(b): return snappedf(b - core, 0.001)))])
	_drop(fx)


# A small hull has no core flash. Its pop starts the motes at once, and never in the past.
func _small_pop() -> void:
	print("-- 4 Eclipse small pop")
	var fx := _fx()
	var s = _ship(fx, "p", "eclipse", "Frigate")
	fx.step(DT)
	fx.dstate["death_pieces"] = []
	var at: float = fx.now
	BEATS._mini_pop(fx, s, Vector3.ZERO, at)
	var motes := _motes(fx)
	_check(motes.size() == BEATS.MOTES and motes.all(func(r): return is_equal_approx(r["at"], at)), "the small pop's motes still start on the pop (%s)" % str(motes.map(func(r): return snappedf(float(r["at"]) - at, 0.001)).slice(0, 1)))
	var births := _body_births(fx)
	_check(births.size() == 1 and is_equal_approx(births[0], at + 0.25), "and its core body still opens 0.25 s in (%s)" % str(births.map(func(b): return snappedf(b - at, 0.001))))
	_drop(fx)


# ---------------------------------------------------------------- 5

func _one_shake() -> void:
	print("-- 5 one shake in the rig")
	var cam := _rig()
	_check(not "shake" in cam and "shake_offset" in cam, "the rig keeps only the shake the effects write")
	var at := cam.position
	cam.shake_offset = Vector2(0.3, 0.2)
	cam.snap()
	_check(is_equal_approx(cam.h_offset, 0.3) and is_equal_approx(cam.v_offset, 0.2) and cam.position.is_equal_approx(at), "that shake still reaches the picture, and the camera's own place holds")
	cam.shake_offset = Vector2.ZERO
	cam.snap()
	_check(is_zero_approx(cam.h_offset) and is_zero_approx(cam.v_offset), "and lets go again")
	cam.get_parent().free()


# ---------------------------------------------------------------- 6

func _modes(code: String) -> Array:
	var found := RegEx.create_from_string("render_mode ([^;]+);").search(code)
	return Array(found.get_string(1).split(",")).map(func(m): return str(m).strip_edges()) if found != null else []


func _wet_fog() -> void:
	print("-- 6 Chorus chips and wounds in gas")
	var fx := _fx()
	var rows := {"chitin chip": RUPTURE.chitin_material(fx), "heavy wound": RUPTURE._material(fx, "wound_lip", true)}
	for asset: String in RUPTURE.MAPS:
		rows[asset] = RUPTURE._material(fx, asset)
	for part: String in rows:
		var m: ShaderMaterial = rows[part]
		var modes := _modes(m.shader.code)
		_check("fog_disabled" in modes and "shadows_disabled" in modes and not "unshaded" in modes and not m.shader.get_shader_uniform_list().is_empty(),
			"%s: lit, and clear of the gas (%s)" % [part, ", ".join(modes)])
	_check("depth_prepass_alpha" in _modes(rows["wound_lip"].shader.code) and not "depth_prepass_alpha" in _modes(rows["heavy wound"].shader.code),
		"the heavy wound still drops the alpha prepass, the lip keeps it")
	_drop(fx)


# ---------------------------------------------------------------- 7

func _rocks() -> void:
	print("-- 7 rock glint")
	var mat := ROCKS.material("stone", {})
	var names: Array = mat.shader.get_shader_uniform_list().map(func(u): return str(u["name"]))
	_check(names.has("rock_radius") or names.has("fresh"), "the rock shader compiles and lists its settings (%d)" % names.size())
	_check(not names.has("debris_glint") and not names.has("sun_v") and not mat.shader.code.contains("glint"), "no glint, and no fixed sun behind it")
	var batch := ROCKS.Batch.new()
	var piece := {"mesh": "frag_00", "xf": Transform3D.IDENTITY, "axis": Vector3.UP, "rate": 0.05, "seed": 0.3, "shadow": false}
	LIVING.add_debris_rocks(batch, [piece], mat)
	var used: Array = batch.groups.values().map(func(g): return g["mat"])
	_check(used.size() == 1 and used[0] != mat and used[0].get_shader_parameter("legacy_debris") == true and mat.get_shader_parameter("legacy_debris") != true,
		"scattered debris still draws with its own copy of the finish, never the far rocks' own")
