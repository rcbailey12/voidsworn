extends SceneTree
# Inspect actual pool bookings before the clock expires the hatch or plays the hit cards.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const W := preload("res://fx/fx_weapons.gd")
const RUNGS := {"rockets": 0.67, "torp": 1.0, "star": 1.28}
const SLIDE := {"rockets": 0.14, "torp": 0.70, "star": 0.22}
var failures := 0


func _init() -> void:
	GUARD.arm(self, "ordnance_light_check")
	_run.call_deferred()


func _check(ok: bool, detail: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL " + detail)


func _run() -> void:
	for quality: String in ["low", "high", "max"]:
		for calm in [false, true]:
			var hull := {}
			var shield := {}
			for faction: String in ["hullbreakers", "sunward", "meridian", "chorus", "eclipse", "glasswrights"]:
				var fx := FX.new()
				root.add_child(fx)
				fx.manual = true
				fx.setup({"quality": quality, "reduce_flashing": calm, "director": false, "seed": 4965})
				var label := "%s %s calm=%s " % [faction, quality, calm]
				var id := "startorp" if faction == "glasswrights" else "torp"
				var lk := W.look_of("torp", id, faction)
				_launch(fx, faction, lk, label)
				_hits(fx, lk, label, hull, shield)
				fx.free()
			for peaks: Dictionary in [hull, shield]:
				_check(peaks.size() == 3 and peaks.rockets < peaks.torp and peaks.torp < peaks.star and peaks.star < 8.0,
					quality + " rocket < torpedo < star < 8 " + str(peaks))
	FX.clear_static()
	print("ordnance_light_check failures: ", failures)
	quit(1 if failures else 0)


# Main's stream spends one randf per card, two per random direction. The rack rhythm has its own stream.
func _launch(fx: FX, faction: String, lk: String, label: String) -> void:
	var base := RandomNumberGenerator.new()
	base.state = fx.rng.state
	var count := 4 if lk == "rockets" else 1
	var fac := fx.faction_info(faction)
	var rhythm := W._volley_rng(fx)
	var saved := rhythm.state
	var pattern := W._volley_pattern(rhythm, count)
	rhythm.state = saved
	var end := W._launch(fx, lk, Vector3.ZERO, Vector3.RIGHT, Vector3.RIGHT * 60.0, 1.0, 3.0,
		fac.weapon, fac, 1.0, 0, false, null, rhythm, 1.0, faction)
	var rounds: Array = fx.dstate.proj
	_check(rounds.size() == count and is_equal_approx(end, 3.0 + pattern.back().phase * 0.03), label + "rack timing")
	fx.now = 1.0
	fx._run_later()
	var rich: bool = fx.quality != "low"
	var cool := faction in ["meridian", "eclipse", "chorus"]
	var draws := 1 + int(rich) + int({"meridian": 4, "eclipse": 4, "chorus": 1}.get(faction, 0))
	for p in rounds:
		# Cell, side, rocket scatter, flight and motor seeds, and the fallback casing's spin.
		draws += (8 if lk == "rockets" else 6) + int(p.mesh.has_meta("exhaust"))
		W._ignite(fx, p, p.eng)
		draws += 1 + int(cool) # nozzle flash or star release, plus the cool puff
		if rich and lk != "star":
			draws += 1 + int(cool or not fx.reduce_flashing) # pop and ring
	for i in draws:
		base.randf()
	_check(fx.rng.state == base.state, label + "launch RNG")
	_check(fx.flash_log.size() == int(lk == "star" and not fx.reduce_flashing), label + "only star release books a flash")
	_check(fx._lev.size() == (2 if rich else 0), label + "one hatch and one ignition above Low")
	if rich and fx._lev.size() == 2:
		var hatch: Array = fx._lev[0]
		var ignite: Array = fx._lev[1]
		var spills := {"meridian": Color(0.68, 0.88, 1.0), "chorus": Color(0.66, 0.88, 0.18), "eclipse": Color(0.68, 0.44, 1.0)}
		_check(hatch[0] == Vector3.ZERO and hatch[4] == spills.get(faction, Color(0.85, 0.9, 1.0)), label + "tube spill")
		_check(hatch[5] == 1 and hatch[6] == 14.0 and hatch[3] == 2.0 and hatch[2] == SLIDE[lk]
			and is_equal_approx(hatch[1], 1.0 - SLIDE[lk]), label + "hatch covers the slide")
		_check(ignite[5] == 1 and ignite[6] == 22.0 and ignite[2] == 0.35 and ignite[1] == rounds[0].t0
			and ignite[4] == rounds[0].eng and is_equal_approx(ignite[3], 5.0 * RUNGS[lk]), label + "lead nozzle")


func _hits(fx: FX, lk: String, label: String, hull: Dictionary, shield: Dictionary) -> void:
	fx._lev.clear()
	fx.flash_log.clear()
	fx.dstate.hit_logging = true
	var base := RandomNumberGenerator.new()
	base.state = fx.rng.state
	var gk: float = W.GUN_K.capital if lk == "rockets" else W.GUN_K.small
	var tg := {"p": Vector3.ZERO, "n": Vector3.LEFT, "gk": gk}
	W._big_hit(fx, null, tg, 3.0, 1.0, Color.WHITE, lk == "star", lk)
	W._crit(fx, null, {"p": tg.p, "n": tg.n, "surface_frame": Transform3D.IDENTITY, "ordnance_surface_hit": true},
		3.0 + W.CRIT_BEAT, 1.0, Color.WHITE)
	_check(fx.flash_log.is_empty(), label + "no hull or crit light flash")
	W._shield_impact(fx, lk, 3, null, tg, 5.0, Vector3.RIGHT, 1.0, 0.0, true, false, false, false)
	_check(fx.flash_log.size() == int(not fx.reduce_flashing), label + "only the shield arc books a flash")
	# Main draws three for the staged hit, one for heat or star fracture, one for the arc, then per-piece draws.
	var draws := 5
	for note in fx.dstate.hit_log:
		draws += int({"spark": 7, "debris": 10, "ember": 5}.get(note.what, 0))
	for i in draws:
		base.randf()
	_check(fx.rng.state == base.state, label + "hit RNG")
	_check(fx._lev.size() == 3, label + "hull, crit and shield")
	if fx._lev.size() != 3:
		return
	var peaks := [5.4 * RUNGS[lk], 4.0, 4.2 * RUNGS[lk]]
	for i in peaks.size():
		var e: Array = fx._lev[i]
		_check(is_equal_approx(e[3], peaks[i] * (0.45 if fx.reduce_flashing else 1.0))
			and is_equal_approx(e[2], 0.54 if fx.reduce_flashing else 0.30), label + "peak and life " + str(i))
	hull[lk] = fx._lev[0][3]
	shield[lk] = fx._lev[2][3]
	var reach: float = fx._lev[0][6]
	_check(lk != "torp" or reach >= 30.0, label + "small torpedo reach")
	_check(lk != "rockets" or is_equal_approx(reach, 25.9), label + "capital rocket reach")
	_check(is_equal_approx(fx._lev[2][6], 25.9), label + "shield reach")
	for at in [3.0, 5.0]:
		fx.now = at
		_check(fx.has_heavy_blast() == (at == 3.0 and lk != "rockets"), label + "SSIL at " + str(at))
	# A point hit (including a star) has no ordnance_surface_hit flag. Use the full crit dispatch.
	fx._lev.clear()
	W._impact(fx, lk, 3, null, tg, 7.0, Color.WHITE, Vector3.RIGHT, {"hull": 14, "crit": true}, 1.0, 0.0)
	_check(fx._lev.size() == 2 and is_equal_approx(fx._lev[1][1], 7.0 + W.CRIT_BEAT)
		and is_equal_approx(fx._lev[1][3], 1.8 if fx.reduce_flashing else 4.0), label + "point crit")
