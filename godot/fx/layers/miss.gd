extends RefCounted
# Issue 3123 run 2 (Ryan, Dec 6 2026 playtest): "when a shot misses it just stops a little off the ship". A miss now
# carries past the target the way its weapon would: beams and lasers run on past the hull and fade, shells and bolts fly
# on and fade, and torpedoes, rockets and the Glasswright star fly on a short way and self-destruct in the air. It uses
# the weapon kits already in game (fx_weapons._burst flash and cool gas, the impact layer's baked threads and the star's
# glass fracture), no separate system.
# A Spread Pattern volley that missed outright bursts at its pass point with a real warhead detonation (issue 4127, #018)
# so missed rounds never vanish silently in mid-air. Craft runs, the ram, flak and the Acid Thorn keep their own pass-by.

const BOOK := preload("res://fx/layers/book.gd")
const LAYERS := preload("res://fx/fx_layers.gd")

const ORDNANCE := ["torp", "rockets", "star"]
const SKIP := ["ram", "guns", "bombs", "sporeb", "tendril"]
# How far past the pass point a miss carries, in the target's hull lengths: far enough to read as flying on at
# camera 170, short enough that ordnance self-destructs near the fight.
const CARRY := {"beam": Vector2(2.6, 3.6), "bolt": Vector2(2.4, 3.4), "ordnance": Vector2(1.1, 1.7)}
const THREADS := {"torp": "lw_impact_threads_torp", "rockets": "lw_impact_threads_rockets"}


static func kind(W, lk: String) -> String:
	if lk in SKIP or W.family_of(lk) == "flak":
		return ""
	if lk in ORDNANCE:
		return "ordnance"
	return "beam" if W.family_of(lk) == "lance" else "bolt"


# Before the shot is drawn: move a miss's end point on past the target, along the shot's own clamped ray. Point defence
# intercepts keep theirs. A local generator keeps the volley's own random sequence unchanged.
static func carry(fx, W, lk: String, tg: Dictionary, from: Vector3, Tg, hd: Dictionary) -> void:
	if not bool(tg.get("miss", false)) or bool(hd.get("pd", false)) or Tg == null or not tg.has("pass"):
		return
	var k := kind(W, lk)
	if k.is_empty():
		return
	var pass_point: Vector3 = tg["pass"]
	var path: Vector3 = (tg["dir"] as Vector3).normalized() if tg.has("dir") and not (tg["dir"] as Vector3).is_zero_approx() else (pass_point - from).normalized()
	if path.is_zero_approx():
		return
	if bool(tg.get("burst", false)):
		tg["p"] = pass_point
		tg["n"] = -path
		tg["dir"] = path
		return
	var r := RandomNumberGenerator.new()
	r.seed = hash([pass_point.snapped(Vector3.ONE * 0.01), lk])
	var span: Vector2 = CARRY[k]
	var past: float = float(Tg.hull.L) * r.randf_range(span.x, span.y)
	tg["p"] = pass_point + path * past
	tg["n"] = -path
	tg["dir"] = path
	tg["carried"] = k
	_log(fx, {"lk": lk, "how": "carry", "kind": k, "past": past, "hull": float(Tg.hull.L)})


static func _detonate_ordnance(fx, W, lk: String, shot_by: String, p: Vector3, T: float, col: Color, dir: Vector3, k: float, near_miss_burst: bool) -> float:
	var rung: float = float(W.ORDNANCE_RUNGS.get(lk, 1.0))
	var weight: float = BOOK.size(fx, {})
	var burst_k := 1.15 if near_miss_burst else 1.0
	var size: float = 2.6 * k * rung * weight * burst_k
	var calm := 0.65 if fx.reduce_flashing else 1.0
	# The warhead's own flash, booked through the flash budget like any gun flash, then its cooling gas.
	W._burst(fx, p, -dir, T, size, "flash", 0.24, col, 3.0 * (1.1 if near_miss_burst else 1.0), 18.0 * rung * burst_k)
	W._burst(fx, p, -dir, T + 0.04, size * 1.15, "cool", 0.6, col, 0.65, 0.0, dir * 1.2 * k, 0.5)
	if near_miss_burst:
		var core_id := "wpn_impact_energy_core" if lk == "star" else "wpn_impact_kinetic_core"
		W.COMBAT_VFX.draw(fx, core_id, p, -dir, T + 0.01, size * 0.95, 0.42, col, 1.25 * calm,
			dir * 0.5 * k * fx.unit, 0.9, 14.0 * rung)
		BOOK.draw(fx, "lw_muzzle_ring", p, -dir, T, size * 1.5, 0.34, col.lerp(Color.WHITE, 0.25), 1.3 * calm, Vector3.ZERO, 0.85, 1.0, 20.0 * rung)
		fx.dst(p, T, 0.22, size * 0.45, size * 2.4, 0, 0.26 * calm)
	if LAYERS.on("impact") or near_miss_burst:
		if lk == "star":
			if BOOK.has("lw_impact_fracture_star"):
				BOOK.draw(fx, "lw_impact_fracture_star", p, dir, T + 0.04, 2.0 * weight * k * burst_k, 0.55, col,
					1.5 if not fx.reduce_flashing else 0.65)
		elif shot_by == "eclipse":
			fx.motes(p, dir, T + 0.02, shot_by, 4.2 * k * weight * rung * burst_k, 0.8)   # issue 4154: obsidian, no threads
			fx.rng.randf()   # the thread card's draw
		else:
			var thread_kind := str(THREADS.get(lk, THREADS["torp"]))
			if BOOK.has(thread_kind):
				var tint: Color = col.lerp(Color(1.0, 0.72, 0.36), 0.5)
				BOOK.draw(fx, thread_kind, p, dir, T + 0.02, 6.0 * k * weight * rung * burst_k, 0.5, tint,
					1.6 * (0.7 if fx.reduce_flashing else 1.0))
	fx.light(p, T, 0.16 if near_miss_burst else 0.14, (1.8 if near_miss_burst else 1.4) * rung * (0.7 if fx.reduce_flashing else 1.0),
		col.lerp(Color.WHITE, 0.4), 0, (24.0 if near_miss_burst else 0.0) * rung)
	if near_miss_burst:
		_log(fx, {"lk": lk, "how": "near_miss_burst", "p": p, "pass": p, "t": T, "size": size})
	else:
		_log(fx, {"lk": lk, "how": "self_destruct", "p": p, "t": T})
	return T + 0.64


# After the flight: how the carried miss ends. Returns the end time, or -1.0 for fx_weapons' own bolt fade.
static func finish(fx, W, lk: String, Tg, tg: Dictionary, T: float, col: Color, dir: Vector3, k: float) -> float:
	if bool(tg.get("burst", false)) and lk in ORDNANCE and tg.has("pass"):
		return _detonate_ordnance(fx, W, lk, str(tg.get("shot_by", "")), tg["pass"], T, col, dir, k, true)
	var how := str(tg.get("carried", ""))
	if how == "beam":
		return T   # the beam itself reaches the far end and fades there; no flare in empty space
	if how != "ordnance":
		return -1.0
	return _detonate_ordnance(fx, W, lk, str(tg.get("shot_by", "")), tg["p"], T, col, dir, k, false)


# The last few misses, for the checks (fx/test/miss_carry_3123_check.gd).
static func _log(fx, row: Dictionary) -> void:
	var log: Array = fx.dstate.get("miss_log", [])
	log.append(row)
	if log.size() > 32:
		log.pop_front()
	fx.dstate["miss_log"] = log
