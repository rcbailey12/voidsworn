extends RefCounted
# Acid Thorns (issue 1877, R437): the Chorus close-in weapon (rules id `tendril`: range 1, 2 shots, acid) is one heavy bone
# thorn grown in a gland and snapped out at the target. Ryan, Nov 24 2026: "Yes bone bolts but we should make sure we actually
# build those not with code and improve the quality" and the name "Acid Thorns". It replaced the old tendril lash (R437:
# "scrap tendrils, that doesn't make sense as a space weapon") and Muse's three other options.
#
# The thorn is a built body, never a code shape: tools/blender/build_sheets/munitions/munitions.py chorus_bolt builds it from
# the Chorus part kit and bakes it with the Chorus paint stack into fx/munition_bodies/chorus_bolt.glb (a pale ridged bone
# point, barbs, dark horn splints round a bile core that shows only in the cracks, sinew wraps, a knuckled butt). The game
# loads it like the torpedoes (fx_weapons._kit_body) with the hull finish (R362).
#
# The gland swells, then the thorn snaps out point first with a slow roll and a trail of bile. On contact the
# intact thorn is gone, with bone and horn shards and an acid splash at the shield or hull. The hull keeps its
# etched mark and acid spot (R398), not the thorn. A miss flies on past and fades.
#
# Palette (factions.md, The Chorus): bone to horn, olive-brown tissue, the faction's bile light from inside only; no lime
# surfaces, no eyes, no metal.

# Issue 2200: fx_weapons.gd preloads this script, so a preload back would be a cycle. load() here only returns the script
# fx_weapons already loaded (the resource cache), so no shot reads the disk in the fight.
static func _fxw() -> GDScript:
	return load("res://fx/fx_weapons.gd")
# The gland, the drops and the pool are baked cards (issue 4197, RULEBOOK 6.9a): wet tissue, the aperture hoop, the wound glow.
# The cards draw no seed or their own, so each beat spends what the old sprites spent and the volley's paths stay put.
static func _book() -> GDScript:
	return load("res://fx/layers/book.gd")


static func _settle(fx, from_state: int, draws: int) -> void:
	fx.rng.state = from_state
	for i in draws:
		fx.rng.randf()


static func _wet(fx, p: Vector3, axis: Vector3, t: float, size: float, life: float, col: Color, power: float, drift := Vector3.ZERO) -> void:
	_fxw().COMBAT_VFX.draw(fx, "motes_tissue", p, axis, t, size, life, col, power, drift, 0.95, 6.0, null, false)


const BONE := Color(0.66, 0.55, 0.38)       # pale bone chips
const ACID := Color(0.30, 0.32, 0.07)       # the acid on the plate: a dark bile wet, never a flat lime glow (Ryan, Nov 24)
const SPEED := 52.0      # world units a second, times fx.unit
const WIND := 0.30       # the gland's swell before the shot
const GAP := 0.35        # spacing of the two shots, times the volley beat
const SCALE := 0.75      # the body against the munition frame (2.3 long). Ryan, Nov 24: "The scale is wrong, similar to past
#                          torpedoes. It looks gigantic": a thorn is smaller than a torpedo (torpedoes draw at 1.0 of the frame)
const TIP := 1.15        # the point's distance from the body's origin, in the munition frame
const MISS_FADE := 0.6
const CRUMBLE_DELAY := 1.15  # after contact, on the effect clock


static func _body(fx, k: float) -> Node3D:
	return _fxw()._projectile_body(fx, "bolt", k * SCALE, Color.WHITE, "chorus")


# One shot. Returns [fire time, impact time, end time] like fx_weapons._shot's arms.
static func shot(fx, from: Vector3, mn: Vector3, to: Vector3, T0: float, beat: float, col: Color, ka: float, A,
		tg: Dictionary, hull_delay := 0.0, mouth_forward := Vector3.ZERO, target = null) -> Array:
	var dv := to - from
	var dist := maxf(dv.length(), 0.01)
	var dir := dv / dist
	var tf: float = T0 + WIND + beat * GAP
	var bk: float = ka * 1.1
	var ft: float = dist / (SPEED * fx.unit) + hull_delay
	var ti: float = tf + ft
	var out: Vector3 = (mn if mn.length_squared() > 0.01 else dir).normalized()
	var fitted := not mouth_forward.is_zero_approx()
	var launch_dir := mouth_forward if fitted else dir
	# the gland swells and glows from inside, then a ring of wet tissue snaps open as the thorn leaves (nothing burns)
	_book().draw(fx, "lw_muzzle_heat", from, launch_dir, tf - WIND, 1.0 * bk, WIND, col, 0.6, Vector3.ZERO, 0.9, 0.0)
	if fitted:
		var W = _fxw()
		W._muzzle(fx, from, launch_dir, tf, col, bk, 18.0, W.MUZZLE_BIO, A)
		var layer = W.LAYERS.mod("muzzle")
		if layer != null:
			layer.thorn(fx, from, launch_dir, tf, BONE.lerp(col, 0.3), bk)
		else:
			_book().draw(fx, "lw_muzzle_ring", from, launch_dir, tf, 1.8 * bk, 0.35, BONE.lerp(col, 0.3), 1.2, Vector3.ZERO, 0.85, 1.0, 16.0)
		out = launch_dir
	else:
		_book().draw(fx, "lw_muzzle_ring", from + dir * 0.4 * bk, dir, tf, 1.8 * bk, 0.35, BONE.lerp(col, 0.3), 1.2, Vector3.ZERO, 0.85, 1.0, 16.0)
	# no spark lines anywhere on this weapon (Ryan, Nov 24: "random low quality sparks"): a few heavy wet drops leave
	# the gland with it and fall away
	var rng_keep: int = fx.rng.state
	_wet(fx, from, launch_dir, tf + 0.02, 1.5 * bk, 0.9, ACID.lerp(BONE, 0.25), 1.0, launch_dir * 1.2 * bk)
	_settle(fx, rng_keep, 9)
	fx.light(from + out * 1.2 * bk, tf - WIND * 0.5, WIND * 0.5 + 0.25, 3.5, col, 1)
	if A != null and A.hull_pivot != null:
		# the ship shudders once with the effort (a muscle squeeze, not a gun's recoil)
		var inv: Transform3D = A.xf().affine_inverse()
		var lp: Vector3 = inv * from
		var back: Vector3 = (inv.basis * (-dir)).normalized()
		fx.later(tf, func l_squeeze() -> void: A.hit_react(fx, 0.3, lp, back, "recoil"))
	var miss := bool(tg.get("miss", false))
	var node := _body(fx, bk)
	var list: Array = fx.dstate.get("thorn_proj", [])
	var thorn := {"node": node, "t0": tf, "t1": ti, "a": from if fitted else from + out * 0.3 * bk, "b": to, "dir": dir, "seed": fx.rng.randf() * TAU,
		"k": bk, "miss": miss, "spd": dist / maxf(ft, 0.001)}
	if fitted:
		thorn["mouth_lead"] = launch_dir * minf(1.5 * fx.unit, dist * 0.25)
	if not miss and tg.has("surface_frame"):
		thorn["contact"] = tg
		thorn["target"] = target
	list.append(thorn)
	fx.dstate["thorn_proj"] = list
	# Issue 5388 (Astra #06): both hits and misses carry the attached light on the moving thorn body up to cutoff.
	# Misses reuse the thorn's existing seed for phase so fx.rng takes zero extra draws.
	thorn["light"] = fx.light_source(node, Vector3.ZERO, col, 1.4, 0.3, 0.0, float(thorn["seed"]) if miss else -1.0)
	for s in 3:
		var u := (s + 0.5) / 3.0
		var v: Vector3 = Vector3(0, -1.5, 0) + fx.rdir() * 0.6
		if not miss:
			v = v.slide(dir) - dir * 0.15
		_wet(fx, from + dir * dist * u, v.normalized(), tf + ft * u, 0.7 * bk, 0.8, ACID.lerp(BONE, 0.2), 0.8, v)
		fx.rng.randf()   # the retired drop's draw
	return [tf, ti, ti + 0.4]


# Reuse the shared shard pool, with the thorn's bone/horn finish and no metal plate ejecta.
static func impact(fx, tg: Dictionary, T: float, col: Color, k: float, target = null, rupture := false) -> void:
	var p: Vector3 = tg["p"]
	var n: Vector3 = tg["n"]
	var shield := bool(tg.get("shield", false))
	# The body breaks at contact. The loose bone's crumble is a later sound, once per landed thorn.
	fx.later(T + CRUMBLE_DELAY, func play_crumble() -> void:
		var sx = fx.sound()
		if sx != null:
			sx.play("hit_thorn_crumble", {"pos": p}))
	if rupture:
		return   # the flight thorn and its acid mark stay; the hull contact belongs to the victim
	var FXW = _fxw()
	# Keep the hull's strike palette from PR 1904. The smaller shield pop takes the shield's own tint.
	var tint: Color = FXW._shield_contact_color(target) if shield else FXW._impact_color(
		FXW._impact_response(target), target, Color(1.0, 0.95, 0.82))
	load("res://fx/layers/flash.gd").contact_pop(fx, p, n, T, 0.10, tint, 1.9 if shield else 6.0, 1.4 * k, 14.0, target, true)
	for j in (3 if shield else 4):
		var v: Vector3 = FXW._outward(n, fx.rcone(n, 1.1), 0.25)
		var speed: float = fx.rng.randf_range(2.6, 6.0) * k
		fx.shd(p + n * 0.1 * k, T, 0.55 + 0.08 * j, v * speed, (0.18 if shield else 0.26) * k, 0.0, 6.0 + j, 0.45, 5.0 + j % 2)
		if j < 2:
			_wet(fx, p, v, T, (1.3 if shield else 1.9) * k, 0.42, ACID.lerp(col, 0.28), 1.0, v * speed * 0.25)
		fx.rng.randf()   # the retired drop's draw
	if not shield:
		_pool(fx, target, tg, T + 0.2, col, k, 1.1, 5, target == null or target.acid_vapour_allowed())


# The acid bubbles and fumes are emitted from the same etched mark even after the ship turns.
static func _pool(fx, target, tg: Dictionary, T: float, col: Color, k: float, size: float, bubbles: int,
		vapour: bool) -> void:
	var W = _fxw()
	for j in bubbles:
		var off := Vector2(fx.rng.randf_range(-1.0, 1.0), fx.rng.randf_range(-1.0, 1.0)) * size * 0.6 * k
		var at: float = T + fx.rng.randf_range(0.1, 2.6)
		fx.later(at, func l_acid_bubble() -> void:
			W._refresh_surface_contact(target, tg)
			var n: Vector3 = tg["n"]
			var t1 := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
			var p: Vector3 = tg["p"]
			p += t1 * off.x + n.cross(t1) * off.y + n * 0.15 * k
			_book().draw(fx, "lw_muzzle_heat", p, n, at, 0.5 * k, 0.35, ACID.lerp(col, 0.3), 0.8, n * 0.6 * k, 0.9, 0.0))
	if not vapour:
		return
	for j in 3:
		var at := T + 0.3 + j * 0.7
		fx.later(at, func l_acid_fume() -> void:
			W._refresh_surface_contact(target, tg)
			var n: Vector3 = tg["n"]
			W._burst(fx, (tg["p"] as Vector3) + n * 0.5 * k, n, at, 1.4 * k, "cool", 1.6, Color(0.34, 0.33, 0.3),
				0.35, 0.0, n * 1.2 * k, 0.3))

static func update(fx, _dt: float) -> void:
	var list: Array = fx.dstate.get("thorn_proj", [])
	if list.is_empty():
		return
	var keep: Array = []
	for p in list:
		var node = p["node"]
		if not is_instance_valid(node):
			continue
		var n3 := node as Node3D
		var now: float = fx.now
		if now < float(p["t0"]):
			keep.append(p)
			continue
		var t1: float = p["t1"]
		var miss: bool = p["miss"]
		var age := now - t1
		if miss and age >= MISS_FADE:
			_recycle(fx, p)
			continue
		var d: Vector3 = p["dir"]
		if p.has("contact"):
			var contact: Dictionary = p["contact"]
			if not contact.has("arrival_p"):
				_fxw()._refresh_surface_contact(p["target"], contact)
			p["b"] = contact.get("arrival_p", contact["p"])
			d = ((p["b"] as Vector3) - (p["a"] as Vector3)).normalized()
		var s: float = float(p["k"]) * SCALE * fx.unit
		var finish: Vector3 = (p["b"] as Vector3) - d * TIP * s
		var u := clampf((now - float(p["t0"])) / maxf(t1 - float(p["t0"]), 0.001), 0.0, 1.0)
		var start: Vector3 = p["a"]
		var pos := start.lerp(finish, u)
		var tangent := d
		if p.has("mouth_lead"):
			# Leave along the turned mouth, then bend onto the original rules contact.
			var c1: Vector3 = start + (p["mouth_lead"] as Vector3)
			var c2 := finish - d * start.distance_to(finish) / 3.0
			var mid := c1.lerp(c2, u)
			var left := start.lerp(c1, u).lerp(mid, u)
			var right := mid.lerp(c2.lerp(finish, u), u)
			pos = left.lerp(right, u)
			tangent = (right - left).normalized()
		var z := tangent.cross(Vector3.UP if absf(tangent.y) < 0.95 else Vector3.FORWARD).normalized()
		var along := Basis(tangent, z.cross(tangent).normalized(), z)
		var roll: float = ((now if miss else minf(now, t1)) - float(p["t0"])) * 6.0 + float(p["seed"])
		if miss and age >= 0.0:
			if p.has("light"):
				p["light"]["on"] = false
			if age > 0.0:
				pos += d * float(p["spd"]) * age
				s *= 1.0 - smoothstep(0.0, MISS_FADE, age)
		n3.global_transform = Transform3D((along * Basis(Vector3.RIGHT, roll)).scaled(Vector3.ONE * s), pos)
		if not miss and age >= 0.0:
			_recycle(fx, p)
			continue
		n3.show()
		keep.append(p)
	fx.dstate["thorn_proj"] = keep


static func _recycle(fx, thorn: Dictionary) -> void:
	if thorn.has("light"):
		thorn["light"]["on"] = false
	_fxw().recycle_projectile(fx, thorn.get("node"))
	thorn.erase("node")


static func release_bodies(fx) -> void:
	for thorn in fx.dstate.get("thorn_proj", []):
		if thorn.has("light"):
			thorn["light"]["on"] = false
		var node = thorn.get("node")
		if is_instance_valid(node):
			node.hide()
			node.queue_free()
