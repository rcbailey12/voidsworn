extends RefCounted
## Issue 4253 (Wave B3 of 4239): the main-thread wreck leash, split out of fx_death.gd with no change in behaviour.
## Issue 1236: an anchored death's fragments and plates come to rest inside its hex; its main pieces slow where they parted.
## fx_death.gd keeps an alias for each constant and a facade for each function. Main thread only (fx.step).
## Preloads nothing; never fx_death.gd.

# ---------------------------------------------------------------- wrecks that block their hex (issue 1236)
# The rules turn a dead cruiser or capital's hex into a wreck that blocks movement and fire (rules "wreck" event). The
# battle anchors that death here, so its pieces, fragments and plates come to rest inside the hex instead of drifting
# across the board. A piece's middle brakes from LEASH_SOFT of its rest limit and never drifts past it; a piece past it
# (a long hull overhangs its hex) is drawn back in, and nothing is ever farther out than where it was born or the rest
# radius. The rest radius (0.8 of the hex radius) is inside the hex's flat edges (0.87).
# Ryan, Nov 20 00:45 UTC (option 1 on 1236): a dreadnought's wreck sits inside its one hex, done by shrinking the wreck.
# Nov 22 he saw it and called it bad, then saw the next try (the biggest piece drawn to the hex centre, the rest
# crumbling) fold one half into the other and called that cheesy and broken. Now the hull's main pieces are never pulled,
# shrunk or removed: they part as they broke and MAIN_BRAKE brings them to rest close together, as in the approved
# one-crack death (issue 1077); on a cruiser or capital they overlap the next hexes, which the rules do not block. The
# small fragments and thrown plates still settle inside the hex (LEASH_*).
const LEASH_SOFT := 0.6        # share of the rest limit where a piece's brake starts
const LEASH_BRAKE := 4.0       # per second, the brake at the rest limit (it ramps up from zero at LEASH_SOFT)
const LEASH_PULL := 1.5        # per second: a piece past its rest limit comes back in at this share of the gap
const LEASH_SHRINK_FROM := 1.5 # seconds after the break: the fragments start to draw in
const MAIN_BRAKE := 1.2        # per second: the hull's main pieces slow to rest where they parted (a part speed of v stops in about v / 1.2)
const LEASH_SETTLED := 5.5     # seconds after the break: each fragment is held hard inside the rest radius
const WRECK_SETTLE_AGE := LEASH_SETTLED + 8.0
const WRECK_REST_SPEED_SQ := 0.01 * 0.01     # world units per effect second
const WRECK_REST_SPIN_SQ := 0.005 * 0.005    # radians per effect second
# STORY_DAMP (fx_death.gd aliases it beside the other STORY_* values): per second, how fast the main pieces' drift slows
# after the split. A planned piece steers to its rest spot at BREAKUP_K_LIN times the way still to go and turns at
# BREAKUP_K_ANG times the turn still to make (_steer).
const STORY_DAMP := 0.5
const BREAKUP_K_LIN := STORY_DAMP + MAIN_BRAKE          # per second, how fast a planned piece's drift dies away
const BREAKUP_K_ANG := (STORY_DAMP + MAIN_BRAKE) * 0.5  # ... and its turn


# A piece's heading on the board plane (_set_rest, _steer).
static func heading(node: Node3D) -> float:
	var x := node.global_basis.x
	return atan2(-x.z, x.x)


# The battle calls this on the rules "wreck" event, before the death plays. radius: the hex's rest radius in world units.
static func anchor_wreck(fx, id: String, centre: Vector3, radius: float) -> void:
	if not fx.dstate.has("anchors"): fx.dstate["anchors"] = {}
	fx.dstate["anchors"][id] = {"c": centre, "r": radius}


# how many pieces of a ship's wreck are still on the board (the battle's fallback hull when a death left none)
static func wreck_pieces(fx, id: String) -> int:
	var n := 0
	for w in fx.dstate.get("wrecks", []):
		if w["id"] != id: continue
		for nd in w["nodes"]:
			if is_instance_valid(nd) and not nd.is_queued_for_deletion(): n += 1
	return n


# every piece of an anchored wreck: its main pieces, its fragments and the plates it threw
static func leashed_nodes(fx, id: String, main_only := false) -> Array:
	var out: Array = []
	for w in fx.dstate.get("wrecks", []):
		if w["id"] != id: continue
		for nd in w["nodes"] + ([] if main_only else w.get("frags", [])):
			if is_instance_valid(nd): out.append(nd)
	if main_only: return out
	for b in fx.dstate.get("debris", []):
		if is_instance_valid(b) and b.visible and _debris_leash(b) == id: out.append(b)
	return out


static func _debris_leash(body: RigidBody3D) -> String:
	return body.get_meta("debris_piece", {}).get("leash", "")


static func _moving_plate(b) -> bool:
	return is_instance_valid(b) and b.visible and not b.freeze and not b.sleeping


static func _leash_mark(fx) -> void:
	var anchors: Dictionary = fx.dstate.get("anchors", {})
	if anchors.is_empty(): return
	for w in fx.dstate["wrecks"]:
		if w.get("settled", false): continue
		var an = anchors.get(w["id"])
		if an == null: continue
		for nd in w["nodes"]:
			if is_instance_valid(nd): _born(nd, an)
		for nd in w.get("frags", []):
			if is_instance_valid(nd): _born(nd, an)
	# New plates are marked at birth. The awake list also picks up plates knocked back into motion by Jolt.
	for b in fx.dstate.get("debris_awake", {}):
		if not _moving_plate(b) or b.has_meta("leash_born"): continue
		var an = anchors.get(_debris_leash(b))
		if an != null: _born(b, an)


static func _leash(fx, dt: float) -> void:
	if dt <= 0.0: return
	var anchors: Dictionary = fx.dstate.get("anchors", {})
	# Ryan, Nov 22 (third look): the hull's main pieces are never pulled, shrunk or removed. They part as they broke and a
	# brake brings them to rest close together where they are (MAIN_BRAKE), so nothing slides into anything. Issue 1236
	# round 4: a planned breakup's pieces are steered to their rest spots (_steer) anchored or not; any other main piece
	# brakes early only on an anchored wreck. Unanchored pieces and hulks keep their parting or drift before braking.
	var brake := exp(-MAIN_BRAKE * dt)
	var abrake := exp(-MAIN_BRAKE * 0.5 * dt)   # Artoo on PR 1737: the halves stop turning too, a little slower
	var linked: bool = fx.get("perf4") != false
	for w in fx.dstate["wrecks"]:
		if w.get("settled", false): continue
		var an = anchors.get(w["id"])
		var age: float = fx.now - float(w["t0"])
		var drawing := age >= LEASH_SHRINK_FROM
		var braking := an != null or age >= LEASH_SETTLED
		for f in w["fires"]:
			if not f.has("vel"): continue
			if (f["node"] as Node).has_meta("rest_at"):
				var st := _steer(f["node"], fx.now)
				f["vel"] = st[0]
				var fa: Vector3 = f.get("ang", Vector3.ZERO)
				f["ang"] = Vector3(fa.x * abrake, st[1], fa.z * abrake)
				continue
			# Issue 4308: a wreck lists its main pieces before any of them drifts, so whether this entry moves one of them
			# is settled the first time it is asked and kept on the entry, not searched for every step.
			var main: bool
			if linked and f.has("main"):
				main = f["main"]
			else:
				main = w["nodes"].has(f["node"])
				if linked: f["main"] = main
			if main:
				if not braking: continue
				f["vel"] = (f["vel"] as Vector3) * brake
				if f.has("ang"): f["ang"] = (f["ang"] as Vector3) * abrake
			elif an != null:
				f["vel"] = _leash_vel(f["node"], f["vel"], an, dt, drawing)
		var bodies_at_rest := true
		for nd in w["nodes"]:
			if is_instance_valid(nd) and nd is RigidBody3D and not nd.freeze and not nd.sleeping:
				bodies_at_rest = false
				var rb := nd as RigidBody3D
				if rb.has_meta("rest_at"):
					var st := _steer(rb, fx.now)
					var spd: float = fx.anim_speed()
					rb.linear_velocity = (st[0] as Vector3) * spd
					rb.angular_velocity = Vector3(rb.angular_velocity.x * abrake, float(st[1]) * spd, rb.angular_velocity.z * abrake)
				elif braking:
					rb.linear_velocity *= brake
					rb.angular_velocity *= abrake
		for nd in w.get("frags", []):
			if not is_instance_valid(nd): continue
			if nd is RigidBody3D and not nd.freeze:
				if nd.sleeping: continue
				bodies_at_rest = false
				if an != null: nd.linear_velocity = _leash_vel(nd, nd.linear_velocity, an, dt, drawing)
			# The small fragments still settle inside the hex, as the thrown plates do.
			if an != null:
				_leash_clamp(nd, an, _rest_limit(nd, an, true) if age >= LEASH_SETTLED else -1.0)
		if age > WRECK_SETTLE_AGE and bodies_at_rest and w["fires"].is_empty() and w.get("cold", false):
			w["settled"] = true
	# Pooled plates have their own lifetime. A hull can knock one awake long after its wreck has settled.
	if anchors.is_empty(): return
	for b in fx.dstate.get("debris_awake", {}):
		if not _moving_plate(b): continue
		var an = anchors.get(_debris_leash(b))
		if an == null: continue
		b.linear_velocity = _leash_vel(b, b.linear_velocity, an, dt)
		_leash_clamp(b, an)


# issue 1236 round 4: a planned piece's drift and turn rate toward its rest spot and heading (_set_rest)
static func _steer(nd: Node3D, now: float) -> Array:
	# _set_rest sets rest_at and rest_yaw together; the defaults (stay put, keep the heading) only cover a piece without them.
	var at := Vector2(nd.global_position.x, nd.global_position.z)
	var to: Vector2 = (nd.get_meta("rest_at", at) as Vector2) - at
	var dyaw := wrapf(float(nd.get_meta("rest_yaw", heading(nd))) - heading(nd), -PI, PI)
	# Spend more of the same travel at ignition, without changing the rest spot or turn rate.
	var kick_age := now - float(nd.get_meta("opening_kick_at", -INF))
	var kick := lerpf(3.2, 1.0, smoothstep(0.0, 0.24, kick_age))
	return [Vector3(to.x, 0.0, to.y) * (BREAKUP_K_LIN * kick), dyaw * BREAKUP_K_ANG]


# where a piece is, for the leash: the middle of its mesh's box (a piece's origin is the mean of its points, which on a
# lopsided chunk of hull can sit far from what the eye reads as the piece), else its origin
static func leash_centre(nd: Node3D) -> Vector3:
	if not nd.has_meta("leash_offset"): _cache_leash_geometry(nd)
	return nd.global_transform * (nd.get_meta("leash_offset", Vector3.ZERO) as Vector3)


# how far the piece reaches from its middle as drawn now, as it turns about the vertical: the farthest point of its real
# mesh from its box middle on the board plane (measured once, unscaled, and kept on the piece; the drift brake uses half the box's longest side until then)
static func leash_half(nd: Node3D) -> float:
	if not nd.has_meta("leash_offset"): _cache_leash_geometry(nd)
	var extent: Vector2 = nd.get_meta("leash_extent", Vector2.ZERO)   # half the box's longest side, and the mesh scale
	return float(nd.get_meta("leash_rad", extent.x)) * extent.y


static func _cache_leash_geometry(nd: Node3D) -> void:
	for ch in nd.get_children():
		if ch is MeshInstance3D and (ch as MeshInstance3D).mesh != null:
			var mi := ch as MeshInstance3D
			var box := mi.mesh.get_aabb()
			var sz := box.size
			nd.set_meta("leash_offset", mi.transform * box.get_center())
			nd.set_meta("leash_extent", Vector2(0.5 * maxf(sz.x, maxf(sz.y, sz.z)), mi.transform.basis.get_scale().x))
			return
	nd.set_meta("leash_offset", Vector3.ZERO)
	nd.set_meta("leash_extent", Vector2.ZERO)


# measure a piece's real reach once (leash_half); a big piece's faces are read only when its wreck starts to draw in
static func _measure_reach(nd: Node3D) -> void:
	if nd.has_meta("leash_rad"): return
	# issue 1395: the cut's worker already measured it from the piece's own vertex arrays (_piece_reach)
	if nd.has_meta("reach_pre"):
		nd.set_meta("leash_rad", float(nd.get_meta("reach_pre")))
		return
	for ch in nd.get_children():
		if ch is MeshInstance3D and (ch as MeshInstance3D).mesh != null:
			var mi := ch as MeshInstance3D
			var mid: Vector3 = mi.mesh.get_aabb().get_center()
			var far := 0.0
			# on the board plane: a big hull's pieces turn mostly about the vertical (issue 461), so their height does not
			# reach across the hex
			for v in mi.mesh.get_faces(): far = maxf(far, (v.x - mid.x) * (v.x - mid.x) + (v.z - mid.z) * (v.z - mid.z))
			nd.set_meta("leash_rad", sqrt(far))   # in the mesh's own units; leash_half scales it as drawn
			return
	nd.set_meta("leash_rad", 0.0)


# how far from the hex centre a piece may ever be: where it was born when that is past the rest radius, else the radius
static func _born(nd: Node3D, an: Dictionary) -> float:
	if nd.has_meta("leash_born"): return float(nd.get_meta("leash_born"))
	var off: Vector3 = leash_centre(nd) - (an["c"] as Vector3)
	off.y = 0.0
	var lim := maxf(float(an["r"]), off.length())
	nd.set_meta("leash_born", lim)
	nd.set_meta("leash_off0", off.length())
	return lim


# where a piece's middle rests: its whole footprint inside the rest radius (whole), or for the drift brake no nearer
# the centre than half the radius, so a big piece still too large for it is not dragged onto its neighbours (drawing
# the wreck together makes it fit)
static func _rest_limit(nd: Node3D, an: Dictionary, whole := false) -> float:
	var lim := float(an["r"]) - leash_half(nd)
	return maxf(0.0, lim) if whole else maxf(float(an["r"]) * 0.5, lim)


static func _leash_vel(nd: Node3D, v: Vector3, an: Dictionary, dt: float, whole := false) -> Vector3:
	var off: Vector3 = leash_centre(nd) - (an["c"] as Vector3)
	off.y = 0.0
	_born(nd, an)
	var lim := _rest_limit(nd, an, whole)
	var d := off.length()
	var soft := lim * LEASH_SOFT
	if d <= soft: return v
	v *= exp(-LEASH_BRAKE * clampf((d - soft) / maxf(lim - soft, 0.001), 0.0, 1.0) * dt)
	if d >= lim:
		var n := off / d
		var out := v.x * n.x + v.z * n.z
		# no outward drift at the rest radius; past it, back in at LEASH_PULL of the gap a second
		v -= n * (out + (d - lim) * LEASH_PULL)
	return v


static func _leash_clamp(nd: Node3D, an: Dictionary, hard := -1.0) -> void:
	var c: Vector3 = an["c"]
	var off: Vector3 = leash_centre(nd) - c
	off.y = 0.0
	var lim := _born(nd, an) if hard < 0.0 else hard
	if off.length() > lim:
		var back := off - off.normalized() * lim
		nd.global_position -= back
