extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Count actual player starts, not requests or pending timers. Keep all existing caps.
const Sfx := preload("res://audio/sfx.gd")
const FX := preload("res://fx/fx.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const VIEW := preload("res://render/ship_view.gd")
const RULES := preload("res://rules/rules.gd")
const WEIGHT := preload("res://fx/weapon_weight.gd")
const BEARING := {"F": Vector3.RIGHT, "P": Vector3.FORWARD, "S": Vector3.BACK,
	"R": Vector3.LEFT, "T": Vector3(1, 0, 1)}
var fails: Array = []
var starts := {}
var peak := {}
var global_peak := 0
var s: Node

func _init() -> void:
	GUARD.arm(self, "salvo_check")  # issue 632: a SCRIPT ERROR or a stuck run ends the check, never waits
	call_deferred("_run")

func _ok(c: bool, message: String) -> void:
	if not c:
		fails.append(message)
		print("  FAIL ", message)

func _started(name: String, _options: Dictionary) -> void:
	starts[name] = int(starts.get(name, 0)) + 1
	var voices: Array = s.by_cue.get(name, [])
	peak[name] = maxi(int(peak.get(name, 0)), voices.size())
	_ok(voices.size() <= int(s.cues[name].max), name + " per-cue cap")
	_ok(s.active.size() <= s.max_voices, "global cap")
	global_peak = maxi(global_peak, s.active.size())
	var audible := false
	for p in voices.back().players:
		if p is AudioStreamPlayer and p.playing:
			audible = true
	_ok(audible, name + " has actually started a player")

func _salvo(name: String, count: int, twin := false) -> void:
	s.stop_all()
	s.salvo.clear()
	starts.clear()
	peak.clear()
	seed(7341)
	for i in count:
		if twin:
			s.gun("gun", false, "twin")
		else:
			s.play(name)
	await create_timer(float(s.cues[name].defer) + 0.15).timeout
	var want := count * (2 if twin else 1)
	_ok(int(starts.get(name, 0)) == want, "%s: %d of %d actual starts" % [name, starts.get(name, 0), want])
	print("  %s%s %d/%d starts, peak %d/%d" % [name, " twin" if twin else "", starts.get(name, 0), want, peak.get(name, 0), s.cues[name].max])

func _salvo_weight() -> void:
	s.stop_all()
	s.salvo.clear()
	s.tail_t = -9.0
	var shots := []
	var tails := []
	var watch := func(name: String, options: Dictionary) -> void:
		if name == "gun_tracer":
			shots.append(options.weight)
		elif name == "salvo_tail":
			tails.append(options.weight)
	s.cue_started.connect(watch)
	for i in 5:
		s.gun("battery", false, "tracer", null, 0.0, "hullbreakers", "scatter")
	await create_timer(0.5).timeout
	s.cue_started.disconnect(watch)
	_ok(shots.size() == 5 and shots.all(func(force): return force == WEIGHT.fire("scatter")),
		"the five overlapping Scatter shots each play at per-shot weight")
	_ok(tails == [WEIGHT.salvo("scatter")] and WEIGHT.salvo("scatter") > WEIGHT.fire("scatter"),
		"only the one shared tail uses the whole salvo weight")
	print("  Scatter per-shot weights %s, shared tail weight %s" % [shots, tails])

func _mixed_salvo_weight(order: Array[String]) -> void:
	s.stop_all()
	s.salvo.clear()
	s.tail_t = -9.0
	var shots: Array[String] = []
	var tails: Array = []
	var watch := func(name: String, options: Dictionary) -> void:
		if name in ["gun_tracer", "gun_flak"]:
			shots.append(options.weapon_id)
		elif name == "salvo_tail":
			tails.append([options.weight, options.gain])
	s.cue_started.connect(watch)
	for wid in order:
		if wid == "scatter":
			s.gun("battery", false, "tracer", null, 0.0, "hullbreakers", wid)
		else:
			s.gun("flak", false, "", null, 0.0, "sunward", wid)
		# Let each shot start in this order, above the cue gaps but inside the shared overlap window.
		await create_timer(0.08).timeout
	await create_timer(0.15).timeout
	s.cue_started.disconnect(watch)
	_ok(shots == order, "mixed volley starts in order: %s" % str(order))
	var expected := [[WEIGHT.salvo("scatter"), float(s.cues.gun_tracer.tail)]]
	_ok(tails == expected, "mixed volley uses the heaviest counted gun, %s: %s" % [order, tails])
	print("  Mixed %s, shared tail [weight, gain] %s" % [shots, tails])

func _slab(parent: Node, length: float) -> MeshInstance3D:
	var hull := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(length, length * 0.2, length * 0.35)
	hull.mesh = box
	parent.add_child(hull)
	return hull

func _check_beam_ends(fx: FX, sprites: POOLS.Pool, result: Dictionary, label: String, target: Node3D, hit: int) -> void:
	var mixed: bool = result.hit_pts.size() == 1 and result.points.size() > 1
	_ok(mixed, label + " includes a hit and a miss")
	if not mixed:
		return
	# The hit follows the target at firing time. A carried miss has no contact.
	var booked_at: float = fx.now
	var shift := Vector3(0, 2.0, 3.0)
	target.position += shift
	fx.now = booked_at + float(result.fires.max())
	fx._run_later()
	for shot in result.points.size():
		var end: Vector3 = result.points[shot]
		var fire_time: float = booked_at + result.fires[shot]
		var flares := 0
		for i in range(0, sprites.pending.size(), sprites.vpp * POOLS.STRIDE):
			if int(sprites.pending[i + 18]) != 13:
				continue
			var p := Vector3(sprites.pending[i + 4], sprites.pending[i + 5], sprites.pending[i + 6])
			# Muzzle flashes also use kind 13. Check both possible target poses.
			if is_equal_approx(sprites.pending[i + 7], fire_time) and (p.is_equal_approx(end) or p.is_equal_approx(end + shift)):
				flares += 1
				_ok(p.is_equal_approx(end + shift), "%s shot %d flare follows the hit" % [label, shot + 1])
		var expected := 1 if shot == hit else 0
		_ok(flares == expected, "%s shot %d has %d endpoint flares, expected %d" % [label, shot + 1, flares, expected])

func _hull_volleys() -> void:
	var rules := RULES.new()
	var error := rules.load_tables("res://rules/data/tables.json")
	_ok(error.is_empty(), error)
	if not error.is_empty():
		return
	var installed := VIEW.manifest()
	var volleys := 0
	var beam_volleys := 0
	var skipped_shots := 0
	var fixtures := 0
	for id in rules.HULLS:
		var hull: Dictionary = rules.HULLS[id]
		var faction := str(hull.get("fac", "sunward"))
		var world := Node3D.new()
		root.add_child(world)
		var fx := FX.new()
		world.add_child(fx)
		fx.manual = true
		fx.defer_initial_cuts = true
		fx.setup({"quality": "low"})
		var shooter: Node3D
		var meshes: Array
		if installed.is_empty() and hull.cls != "Squadron":
			# Source-only CI exercises the real surface-ray fallback for each loadout.
			shooter = _slab(world, VIEW.HT.drawn_length("", hull.cls))
			meshes = [shooter]
			fixtures += 1
		else:
			var view := VIEW.new()
			world.add_child(view)
			view.setup({"id": id, "tpl": id, "cls": hull.cls, "fac": faction, "facing": 0}, Vector3.ZERO)
			shooter = view
			meshes = view.meshes
			if installed.get("ships", {}).has(view.code):
				_ok(view.a4, "%s loaded its installed ship model (%s)" % [id, view.code])
			elif hull.cls != "Squadron":
				_ok(installed.get("hulls", {}).has(view.code) or installed.get("hi", {}).has(view.code),
					"%s has an installed hull (%s)" % [id, view.code])
		fx.add_ship(id, shooter, {"cls": hull.cls, "faction": faction, "meshes": meshes, "shielded": false})
		var target := _slab(world, 12.0)
		fx.add_ship("target", target, {"meshes": [target], "shielded": false})
		for slot in hull.w.size():
			var mount: Array = hull.w[slot]
			var wid: String = mount[0]
			var weapon: Dictionary = rules.WPN[wid]
			var shots: Array = []
			shots.resize(int(weapon.shots))
			var check_beam := wid == "pulsar" and shots.size() > 1
			var bearing: Vector3 = BEARING[mount[1]]
			var sprites: POOLS.Pool = fx.pools["spr"]
			var label := "%s slot %d (%s)" % [id, slot, wid]
			# Give each pulsar shot a turn as the only hit in a mixed volley.
			for hit in range(shots.size() if check_beam else 1):
				target.position = bearing.normalized() * 75.0
				shots.fill(false)
				if check_beam:
					shots[hit] = true
					sprites.flush()
				var result := fx.volley(id, weapon.k, "target", {"slot": slot, "weapon_id": wid, "shots": shots})
				var lost := int(result.get("skipped", 0))
				var fired: bool = lost == 0 and result.fires.size() == shots.size()
				_ok(fired, "%s: %d skipped, %d/%d fired" % [label, lost, result.fires.size(), shots.size()])
				if fired and check_beam:
					_check_beam_ends(fx, sprites, result, label, target, hit)
					beam_volleys += 1
				skipped_shots += lost
				volleys += 1
		fx.release()
		world.free()
		VIEW.clear_look_cache()
		await process_frame
	_ok(volleys > 0, "hull walk exercised weapon slots")
	_ok(beam_volleys > 0, "hull walk exercised mixed prism lance volleys")
	print("  %d hull templates, %d volleys, %d skipped shots (%d stand-in hulls)" % [rules.HULLS.size(), volleys, skipped_shots, fixtures])
	print("  %d mixed prism lance volleys checked for end flares" % beam_volleys)

func _stage3_voice_caps() -> void:
	_ok(s.max_voices == 64, "5030 desktop voice pool is 64 (got %d)" % s.max_voices)
	# Simultaneous capital bass_drop (max=2, gap=0.15, defer=0.45) staggers without premature drop.
	s.stop_all()
	starts.clear()
	s.play("bass_drop")
	s.play("bass_drop")
	await create_timer(float(s.cues["bass_drop"].defer) + 0.1).timeout
	_ok(int(starts.get("bass_drop", 0)) == 2, "5030 two rapid bass_drop calls both fire (%d)" % int(starts.get("bass_drop", 0)))
	s.stop_all()
	for i in 2:
		s.last.clear()
		s.play("bass_drop", {"duration": 1.0})
	_ok(s.by_cue.get("bass_drop", []).size() == 2, "5030 two simultaneous bass_drop voices stay active (%d)" % s.by_cue.get("bass_drop", []).size())
	# Multi-hit hit_heavy (max=6) and hero lance/torp (max=5, defer=0.80) fire cleanly.
	s.stop_all()
	for i in 6:
		s.last.clear()
		s.play("hit_heavy", {"duration": 1.0})
	_ok(s.by_cue.get("hit_heavy", []).size() == 6, "5030 six simultaneous hit_heavy voices stay active (%d)" % s.by_cue.get("hit_heavy", []).size())
	s.stop_all()
	starts.clear()
	for i in 5:
		s.play("lance")
		s.play("torp")
	await create_timer(float(s.cues["lance"].defer) + 0.15).timeout
	_ok(int(starts.get("lance", 0)) == 5 and int(starts.get("torp", 0)) == 5,
		"5030 five rapid lance and torp calls all fire (lance=%d torp=%d)" % [int(starts.get("lance", 0)), int(starts.get("torp", 0))])
	# High-priority hero cues enter and survive 64-voice pri 0/1 filler saturation.
	s.stop_all()
	for cue_name in ["patter_hull", "patter_shield", "hit_debris_settle", "chunk_cool",
			"gun_shell", "gun_las", "gun_plasma", "gun_needle", "gun_spine", "gun_flak", "gun_tracer", "gun_glob",
			"hit", "hit_las", "hit_plasma", "hit_rail", "hit_wet", "hit_glass", "shield"]:
		for i in int(s.cues[cue_name].max):
			if s.active.size() >= s.max_voices:
				break
			s.last.clear()
			s.play(cue_name, {"duration": 2.0})
	_ok(s.active.size() == 64, "5030 pri 0/1 chatter saturates all 64 slots (%d)" % s.active.size())
	for spec in [["bass_drop", 2], ["shield_break", 4], ["lance", 2], ["torp", 2]]:
		for i in int(spec[1]):
			s.last.clear()
			s.play(str(spec[0]), {"duration": 2.0, "tag": "hero_5030"})
	for cue_name in ["patter_hull", "chunk_cool", "gun_shell", "gun_las", "hit"]:
		for i in int(s.cues[cue_name].max):
			s.last.clear()
			s.play(cue_name, {"duration": 2.0})
	for spec in [["bass_drop", 2], ["shield_break", 4], ["lance", 2], ["torp", 2]]:
		var kept: int = s.by_cue.get(str(spec[0]), []).filter(func(v): return v.tag == "hero_5030").size()
		_ok(kept == int(spec[1]), "5030 %s survives 64-voice pri 0/1 saturation (%d/%d)" % [spec[0], kept, int(spec[1])])
	s.stop_all()

func _run() -> void:
	s = Sfx.new()
	root.add_child(s)
	await process_frame
	s.cue_started.connect(_started)
	_ok(s.max_voices == 64, "desktop voice pool defaults to 64")
	for name in s.cues:
		if not name.begins_with("gun_"):
			continue
		var c: Dictionary = s.cues[name]
		_ok(float(c.defer) >= maxf(float(c.gap) * 2.5, float(c.gap) * int(c.max)), name + " defer validation")
		await _salvo(name, 20)
	await _salvo("gun_shell", 20, true)
	await _salvo_weight()
	await _mixed_salvo_weight(["scatter", "flak", "flak", "flak"])
	await _mixed_salvo_weight(["flak", "flak", "flak", "scatter"])
	# Additional overload: guns plus pri=1 impact voices push past 64 so the global cap bites without blocking any gun start.
	s.stop_all()
	starts.clear()
	global_peak = 0
	for filler in ["hit", "hit_las", "hit_plasma", "hit_rail", "hit_wet", "hit_glass", "hit_obsidian", "hit_acid", "hit_glance", "shield"]:
		for i in int(s.cues[filler].max):
			s.last.clear()
			s.play(filler, {"duration": 2.0})
	s.last.clear()
	var longest := 0.0
	for name in s.cues:
		if name.begins_with("gun_"):
			longest = maxf(longest, float(s.cues[name].defer))
			for i in 20:
				s.play(name)
	await create_timer(longest + 0.15).timeout
	for name in s.cues:
		if name.begins_with("gun_"):
			_ok(int(starts.get(name, 0)) == 20, name + " loses no starts in mixed overload")
	_ok(global_peak == s.max_voices, "mixed overload actually reaches the global cap")
	print("  mixed overload 200/200 gun starts, global peak %d/%d" % [global_peak, s.max_voices])
	await _stage3_voice_caps()
	# stop_all must also cancel starts that have not yet come due.
	s.stop_all()
	starts.clear()
	for i in 20:
		s.play("gun_sq")
	s.stop_all()
	var before := int(starts.get("gun_sq", 0))
	await create_timer(float(s.cues.gun_sq.defer) + 0.1).timeout
	_ok(int(starts.get("gun_sq", 0)) == before, "stop_all cancels pending starts")
	s.free()
	await _hull_volleys()
	print("SALVO CHECK ", "PASS" if fails.is_empty() else "FAIL (%d)" % fails.size())
	quit(0 if fails.is_empty() else 1)
