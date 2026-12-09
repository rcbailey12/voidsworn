extends RefCounted
# Issue 1586 (Neon's Nov 21-22 death and hull FX audit): more death variety without per-ship bakes. A death is now
# faction tell x kill cause x hull tier archetype x what stays after. fx_death.gd keeps the break itself; this file adds the
# one-shot beats on top, all from the shared pools (fx.spr, fx.spark, fx.rib, fx.shd, fx.light), so no
# death adds a node, a material or a per-frame mesh. View only: the rules never see any of it.
#
#   kill cause (on the death frame, fx_death._death_inner and _hulk):
#     flay   gauss or doom: gas jets punch out along the shot line, spall at the entry and the exit, extra shreds at the break
#     ram    the ram's crush: metal sparks at the struck point, the pieces spin hard off centre (fx_death reads death_spin)
#     board  a scuttled hull: it goes dark as a hulk, airlock vents along the mid hull, no reactor blast
#     tidal  the Hollow Sun's pull: a white-gold flare on the sunward edge and spall drawn toward the star
#     dark   a burnout: corridor lights stutter out over about 2 s, one emergency beacon blinks, a slow dead drift
#   faction beat (at the break, big hulls): Sunward ember ticks on the hot seams for 4 to 6 s, Navy blackout on one frame,
#     Hullbreaker tether snap with scrap and late cook-offs, Glasswright fracture web in the tell, Eclipse inward snap,
#     Chorus twitches
#   small hulls (frigates, destroyers): one of four seeded archetypes, see ARCH_*
#   strike craft: a 0.35 s smoky corkscrew and two faction flecks
#   afterlife: a big wreck gives 2 or 3 quiet micro pops (ember or vent) over the 10 s after it settles (from issue 1587)
#
# Each beat that fires is noted on the ship (meta "death_beats"; a few short strings a death) for the checks.

const LOOK := preload("res://fx/faction_look.gd")
const DEBRIS := preload("res://fx/layers/debris.gd")
const BOOK := preload("res://fx/layers/book.gd")
const DAMAGE_PLUME := preload("res://fx/fx_damage_plume.gd")
const SH := preload("res://fx/fx_shaders.gd")
const ARCH_TORCH := 0      # about 25%: the drive over-flares for 0.6 s and drives the hull into an arcing spiral
const ARCH_SNAP := 1       # about 30%: a sharp mid-hull flash and 2 or 3 spinning pieces thrown clean apart
const ARCH_ROLL := 2       # about 25%: a hard roll, a bright flank vent jet, a dead tumble, no big fireball
const ARCH_POP := 3        # about 20%: a compact faction pop
const ARCH_NAMES := ["torch", "snap", "roll", "pop"]
const AFTER_FROM := 3.0    # the afterlife's quiet pops: from this many seconds after the break...
const AFTER_TO := 10.0     # ...to this
const CABLE_MAX_GAP_SHARE := 0.85  # max beam-relative Hullbreaker tether cable span before early snap (Ryan Dec 9 rule 1)


static func note(s, beat: String) -> void:
	var b: Array = s.get_meta("death_beats", [])
	b.append(beat)
	s.set_meta("death_beats", b)


static func beats(s) -> Array:
	return s.get_meta("death_beats", [])


static func _col(s, key: String, fallback: Color) -> Color:
	return _death().dcol(s, key, fallback)


# fx_death.gd, loaded on use (it preloads this file).
static func _death() -> GDScript:
	return load("res://fx/fx_death.gd")


# The last hull hit (hull space): [point, direction], or the core and the starboard line when there is none.
static func _shot(fx, s) -> Array:
	var last = s.get_meta("last_hit", [])
	if last is Array and last.size() >= 3 and fx.now - float(last[2]) < 2.5:
		return [last[0], (last[1] as Vector3).normalized()]
	return [s.hull.core, Vector3(0, 0, -float(s.hull.stb_z)).normalized()]


# Which archetype a small hull dies with: seeded by its id and the battle's death count, so a replay dies the same way.
static func pick_arch(fx, s) -> int:
	if s is Object and s.has_meta("death_arch_force"):   # the look bench shows each archetype on purpose
		return int(s.get_meta("death_arch_force"))
	var h := posmod(hash(str(s.id)) + int(fx.stats.get("deaths", 0)) * 7919, 100)
	return ARCH_TORCH if h < 25 else (ARCH_SNAP if h < 55 else (ARCH_ROLL if h < 80 else ARCH_POP))


# ---------------------------------------------------------------- the death frame

# Called by fx_death._death_inner on a breaking (not hulk, not Chorus) death, after its timeline is set.
static func on_death(fx, s, cause: String, T: float, cut_at: float) -> void:
	if _death().melting(s):
		note(s, "melt")   # R398: an acid melt keeps its own clean look: no faction tell, no archetype, no smoke or vapour
		return
	match cause:
		"flay": _flay(fx, s, T, cut_at)
		"ram": _ram(fx, s, T)
		"tidal": _tidal(fx, s, T, cut_at)
	if not s.death_big and not s.squadron and s.faction != "chorus":
		var a := pick_arch(fx, s)
		s.set_meta("death_arch", a)
		note(s, "arch_" + ARCH_NAMES[a])
		if a == ARCH_TORCH:
			# the drive flares for 0.6 s (fx_ship.update keeps the flare while death_flare_until runs)
			s._eng_cur = 1.7
			s.set_meta("death_flare_until", T + 0.6)
		elif a == ARCH_ROLL:
			for j in 5:
				fx.later(T + 0.08 + j * 0.11, _roll_vent.bind(fx, s))
	if s.death_big and s.faction == "ithar":
		note(s, "web")   # fx_death shades the cracks directly on the glass's baked pane seams
	if s.death_big and s.faction == "hegemony":
		_blackout(s, T + maxf(cut_at - 0.05, 0.0))   # all dark a few frames before the pieces part


# A Chorus rupture keeps its own approved look; a ram or the star's pull adds its cue on top (Codex review of PR 1666).
static func cause_cues(fx, s, cause: String, T: float, cut_at: float) -> void:
	if _death().melting(s):
		return
	match cause:
		"ram": _ram(fx, s, T)
		"tidal": _tidal(fx, s, T, cut_at)


# Called by fx_death._hulk once the cold hulk exists (cause dark, hulk or board).
static func on_hulk(fx, s, node: Node3D, cause: String) -> void:
	var ref := weakref(node)
	if cause == "board":
		note(s, "board")
		for j in 4:
			fx.later(fx.now + 0.15 + j * 0.28, _airlock.bind(fx, s, ref, j))
	else:
		note(s, "burnout")
		_corridors(fx, s, ref)
		for j in 5:
			fx.later(fx.now + 0.6 + j * 1.25, _beacon.bind(fx, s, ref))


# gauss or doom: three or four punctures along the shot line, each a fast vapour jet along the shot, with spall at the entry
# and the exit, through the tell
static func _flay(fx, s, T: float, cut_at: float) -> void:
	note(s, "flay")
	var sh := _shot(fx, s)
	var lp: Vector3 = sh[0]
	var ld: Vector3 = sh[1]
	var h = s.hull
	var L: float = h.L
	var exit_hit: Dictionary = h.ray(lp + ld * (L + h.W + 2.0), -ld)
	var lx: Vector3 = exit_hit.get("p", lp + ld * h.W)
	var entry: Dictionary = h.contact_surface(lp, -ld, true)
	var pts: Array = [entry.p] if not entry.is_empty() else []
	if not exit_hit.is_empty(): pts.append(exit_hit.p)
	for u in [0.33, 0.66]:
		var q: Vector3 = lp.lerp(lx, u) + Vector3(L * 0.08 * (u - 0.5), 0.0, 0.0)
		var up: Dictionary = h.ray(q + Vector3.UP * (h.H + L * 0.2), Vector3.DOWN)
		if not up.is_empty():
			pts.append(up["p"])
	var span: float = maxf(cut_at, 0.4)
	var dw: Vector3 = s.dir_world(ld)
	var glow: Color = _col(s, "light", LOOK.core(s.faction))
	for i in pts.size():
		var t := T + span * (0.15 + 0.7 * float(i) / float(maxi(pts.size() - 1, 1)))
		fx.later(t, _jet.bind(fx, s, pts[i], dw, glow, i == 0))
	note(s, "flay_jets_%d" % pts.size())


static func _jet(fx, s, lp: Vector3, dw: Vector3, _glow: Color, entry: bool) -> void:
	if not is_instance_valid(s.root):
		return
	if s.has_meta("death_hidden"): return
	var frame: Transform3D = _death().rupture_pose(s)
	var p: Vector3 = frame * lp
	var L: float = s.hull.L
	for j in 5:
		_wisp(fx, s, p, fx.now + j * 0.03, 0.55, L * 0.045, fx.rcone(dw, 0.12) * L * (0.9 - j * 0.1), 0.5, frame)
	var away: Vector3 = -dw if entry else dw
	for j in 8:
		fx.spark(p, fx.now + fx.rng.randf() * 0.04, 0.3 + fx.rng.randf() * 0.2, s.faction, 4.0, 0.05, maxf(L * 0.003, 0.03),
			fx.rcone(away, 0.5) * L * fx.rng.randf_range(0.5, 1.0), 1.2, 0.0, 0.0, fx.SparkRole.DEATH)


static func _wisp(fx, s, p: Vector3, t: float, life: float, reach: float, vel: Vector3, density: float, frame = null) -> void:
	_death().gas_puff(fx, s, p, (Vector3.UP + vel.normalized()).normalized(), t, reach, life, vel, frame, density)
	# Preserve the old sprite's draws so the next gameplay-facing scatter stays seeded.
	fx.rng.randf()
	for k in 2: fx.rdir()


static func debris(fx, s, p: Vector3, t: float, life: float, vel: Vector3, size: float, heat: float,
		spin := 4.0, drag := 0.3, _tint := 0.0) -> void:
	DEBRIS.death_fragment(fx, s, p, t, life, vel, size, heat, spin, drag)



# a ram kill: the crush at the struck point throws sparks along the plating, and the pieces will spin off centre
static func _ram(fx, s, T: float) -> void:
	note(s, "ram")
	var sh := _shot(fx, s)
	if bool(s.get_meta("death_ram_prow", false)):
		# the rammer dies of its own recoil: the crush is at its prow, never at some earlier hit (Codex review of PR 1666)
		var h = s.hull
		var pr: Dictionary = h.ray(h.c + Vector3(h.L, 0, 0), Vector3(-1, 0, 0))
		sh = [pr.get("p", h.c + Vector3(h.L * 0.5, 0, 0)), Vector3(-1, 0, 0)]
		note(s, "ram_prow")
	var p: Vector3 = s.to_world(sh[0])
	var dw: Vector3 = s.dir_world(sh[1])
	var L: float = s.hull.L
	s.set_meta("death_spin", 1.0 if posmod(hash(str(s.id)), 2) == 0 else -1.0)
	if s.has_meta("death_rupture"):
		return   # the torn hull keeps the spin. Its recipe owns all thrown matter.
	if _death()._pilot_surface_death(s):
		var hit: Dictionary = s.hull.contact_surface(sh[0], -Vector3(sh[1]), true)
		if hit.is_empty(): return
		p = s.to_world(hit.p)
		fx.record_surface_origin(s, "death debris", p, s.xf())
	var wet: bool = int(s.fac.get("wound_kind", 0)) == 1
	var col: Color = s.fac.damage_glow if wet else fx.spark_colour(s.faction, fx.SparkRole.DEATH)
	for j in 26:
		var d: Vector3 = fx.rdir()
		d = (d - dw * d.dot(dw) * 0.8).normalized()
		if wet:   # the Chorus tears, it does not spark: wet flecks along the hide
			if j % 2 == 0:
				debris(fx, s, p, T + fx.rng.randf() * 0.12, 0.5, d * L * fx.rng.randf_range(0.2, 0.5), L * 0.018, 0.0)
			continue
		fx.spark(p, T + fx.rng.randf() * 0.12, 0.25 + fx.rng.randf() * 0.3, s.faction, 5.0, 0.06, maxf(L * 0.003, 0.03),
			d * L * fx.rng.randf_range(0.4, 1.0), 1.5, 0.0, 0.0, fx.SparkRole.DEATH)
	for j in 3:
		debris(fx, s, p, T + j * 0.04, 1.8, fx.rcone(-dw, 0.7) * L * 0.12, L * 0.006, 0.6)
	fx.light(p, T, 0.25, 2.5, col, 1)


# the Hollow Sun pulls: a white-gold flare on the hull's sunward edge and spall streaming toward the star
static func _tidal(fx, s, T: float, cut_at: float) -> void:
	if fx.well == Vector3.INF:
		return
	note(s, "tidal")
	if s.has_meta("death_rupture"):
		return   # keep the pull on the pieces without the gold flare and spall
	var h = s.hull
	var dl: Vector3 = (s.root.global_transform.affine_inverse().basis * (fx.well - s.to_world(h.c))).normalized()
	var edge: Dictionary = h.ray(h.c + dl * (h.L + 2.0), -dl)
	if _death()._pilot_surface_death(s):
		edge = h.contact_surface(h.c, dl, true)
		if edge.is_empty(): return
	var p: Vector3 = s.to_world(edge.get("p", h.c + dl * h.L * 0.5))
	if _death()._pilot_surface_death(s): fx.record_surface_origin(s, "death flash", p, s.xf())
	var to_sun: Vector3 = (fx.well - p).normalized()
	var gold := LOOK.core(s.faction).lerp(Color.WHITE, 0.55)
	var L: float = h.L
	fx.light(p, T + 0.1, maxf(cut_at, 0.6), 3.0, gold, 1)
	fx.spr(p, T + 0.1, maxf(cut_at, 0.6), gold, 1.2, L * 0.05, L * 0.12, 18)
	for j in 14:
		fx.spark(p, T + 0.1 + j * maxf(cut_at, 0.6) / 14.0, 0.6, s.faction, 3.0, 0.08, maxf(L * 0.003, 0.03),
			fx.rcone(to_sun, 0.35) * L * 0.6, 0.2, 0.0, 0.0, fx.SparkRole.DEATH)


# A small hull rolling over vents hard from one flank.
static func _roll_vent(fx, s) -> void:
	if not is_instance_valid(s.root) or s.has_meta("death_hidden"):
		return
	var pose: Transform3D = s.get_meta("death_motion", Transform3D.IDENTITY)
	var xf: Transform3D = s.root.global_transform * pose
	var p: Vector3 = xf * (s.hull.c + Vector3(0, 0, s.hull.W * 0.5))
	var n: Vector3 = (xf.basis * Vector3(0, 0, 1)).normalized()
	if _death()._pilot_surface_death(s):
		var hit: Dictionary = s.hull.contact_surface(s.hull.c, Vector3.BACK, true)
		if hit.is_empty(): return
		xf = _death()._death_pose(s, pose)
		p = xf * hit.p
		n = (xf.basis * Vector3(hit.n)).normalized()
		fx.record_surface_origin(s, "death vent", p, xf)
	_wisp(fx, s, p, fx.now, 0.45, s.hull.L * 0.12, n * s.hull.L * 0.9, 0.6)


# A scuttled hull vents through its airlocks along the mid hull, one after another.
static func _airlock(fx, s, ref: WeakRef, j: int) -> void:
	var node := ref.get_ref() as Node3D
	if not is_instance_valid(node):
		return
	var h = s.hull
	var x: float = h.box.position.x + h.L * (0.35 + 0.1 * j)
	var side := 1.0 if j % 2 == 0 else -1.0
	var hit: Dictionary = h.ray(Vector3(x, h.c.y, h.c.z + side * (h.W + 2.0)), Vector3(0, 0, -side))
	if hit.is_empty():
		return
	var p: Vector3 = node.global_transform * (hit["p"] as Vector3)
	var n: Vector3 = (node.global_transform.basis * (hit["n"] as Vector3)).normalized()
	for k in 4:
		_wisp(fx, s, p, fx.now + k * 0.05, 1.1, h.L * 0.05, n * h.L * 0.35, 0.45)
	note(s, "airlock")


# A burnt-out hull's corridor lights stutter out over about 2 s: a few warm points on its plating flicker, then die.
static func _corridors(fx, s, ref: WeakRef) -> void:
	var node := ref.get_ref() as Node3D
	if not is_instance_valid(node):
		return
	var h = s.hull
	var col: Color = _col(s, "light", s.fac.damage_glow)
	for i in 6:
		var c: Dictionary = h.random_sample(-1, 1.0)
		if c.is_empty():
			continue
		var lp: Vector3 = (c["p"] as Vector3) + (c["n"] as Vector3) * h.L * 0.004
		var last := 0.6 + 1.4 * float(i) / 5.0
		if fx.reduce_flashing:
			# Reduced Flashing (Neon on PR 1666): no 5 to 11 Hz stutter; each light holds, then fades once over 1.5 s
			fx.spr(node.global_transform * lp, fx.now, last + 1.5, col, 0.7, h.L * 0.006, h.L * 0.006, 18)
			continue
		var t := 0.0
		while t < last:
			var on: float = 0.05 + fx.rng.randf() * 0.12
			fx.later(fx.now + t, func l_corridor() -> void:
				var nd := ref.get_ref() as Node3D
				if is_instance_valid(nd):
					fx.spr(nd.global_transform * lp, fx.now, on, col, 0.9, h.L * 0.006, h.L * 0.006, 18))
			t += on + 0.04 + fx.rng.randf() * 0.18
	note(s, "corridors")


static func _beacon(fx, s, ref: WeakRef) -> void:
	var node := ref.get_ref() as Node3D
	if not is_instance_valid(node):
		return
	var h = s.hull
	var top: Dictionary = h.ray(h.c + Vector3.UP * (h.H + h.L * 0.2), Vector3.DOWN)
	var p: Vector3 = node.global_transform * (top.get("p", h.c) as Vector3)
	var col: Color = s.fac.damage_glow
	if fx.reduce_flashing:
		fx.spr(p, fx.now, 0.9, col, 0.6, h.L * 0.008, h.L * 0.010, 18)   # a slow soft pulse
	else:
		fx.spr(p, fx.now, 0.22, col, 1.4, h.L * 0.008, h.L * 0.012, 18)
	note(s, "beacon")


# A strike craft's loss: a 0.35 s smoky corkscrew from where it was hit and two small faction flecks.
static func corkscrew(fx, s, p: Vector3, frame: Transform3D) -> void:
	note(s, "corkscrew")
	var L: float = maxf(s.hull.L, 0.5)
	var fwd: Vector3 = frame.basis.x.normalized()
	var side: Vector3 = frame.basis.z.normalized()
	var up: Vector3 = frame.basis.y.normalized()
	var life := 0.70
	var base_smoke: float = _death().dsmoke(s)
	var wing_smoke: float = maxf(base_smoke, 0.42) if base_smoke > 0.0 else 0.0
	for j in 6:
		var u := float(j) / 5.0
		var a := u * TAU * 1.5
		var trail: Vector3 = fwd * L * 0.65 * u - up * L * 0.45 * u * u + (side * cos(a) + up * sin(a)) * L * 0.14
		# Build the trail through drift. Every wisp is born at the craft, not already out on the corkscrew.
		var vel := fwd * L * 0.12 + trail / life
		if wing_smoke > 0.0:
			var plume := DAMAGE_PLUME.puff(fx, s.faction, p, (Vector3.UP + vel.normalized()).normalized(),
				fx.now + u * 0.32, L * 0.28, life, wing_smoke, vel, 0.92, 0.95, false)
			if plume != null:
				plume.set_meta("spawn_frame", frame)
				fx.record_spawn(s, p, false, frame)
		fx.rng.randf()
		for k in 2: fx.rdir()
	var ember_col: Color = _col(s, "spark", LOOK.core(s.faction))
	for j in 2:
		debris(fx, s, p, fx.now, 1.2, (fwd + fx.rdir() * 0.6).normalized() * L * 0.8, L * 0.04, 0.4, 6.0, 0.3, 0.6)
		# Issue 3376 (RULEBOOK 6.9a): authored ember flipbook replacing untextured STREAK k==8 wing sparks.
		var ed: Vector3 = fx.rdir()
		BOOK.draw(fx, "lw_impact_embers", p, ed, fx.now, maxf(L * 0.24, 0.45), 0.35, ember_col, 2.4, ed * L * 0.55, 1.0, 1.0, 6.0, null)


# ---------------------------------------------------------------- the break

# Called by fx_death._break_up_inner once the wreck exists. center: where the hull broke (world).
static func on_break(fx, s, wreck: Dictionary, cause: String, center: Vector3, xf: Transform3D) -> void:
	if _death().melting(s):
		return   # R398, as on_death
	var nodes: Array = wreck.get("nodes", [])
	var L: float = s.hull.L
	var T: float = fx.now
	if s.has_meta("death_rupture"):
		if s.death_big:
			_twitch(fx, s, nodes, T)
		return
	if cause == "flay":
		var sh := _shot(fx, s)
		spawn_shreds(fx, s, center, (xf.basis * (sh[1] as Vector3)).normalized() * L * 0.35, 5 if s.death_big else 2)
	if s.death_big:
		match s.faction:
			"voidsworn": _embers(fx, s, nodes, T)
			"corsair": _tether(fx, s, wreck, nodes, T)
			"ithar":
				# Issue 2814: no shafts across empty space. Keep the old draws so the rest of the death stays seeded.
				# Each of the four shafts drew two direction values and, only with flash off, one ribbon seed.
				var shaft_draws := 8 if preload("res://fx/fx_layers.gd").on("flash") else 12
				for j in shaft_draws:
					fx.rng.randf()
			"deathless": _implode(fx, s, center, T)
			"chorus": _twitch(fx, s, nodes, T)
		if s.faction != "chorus":
			_afterlife(fx, s, nodes, T)
		return
	match int(s.get_meta("death_arch", -1)):
		ARCH_SNAP:
			spawn_shreds(fx, s, center, Vector3.ZERO, 3)
			fx.light(center, T, 0.12, 3.5, _col(s, "light", LOOK.core(s.faction)), 1)
		ARCH_POP:
			_mini_pop(fx, s, center, T)


# ARCH_ROLL's end (fx_death._break_up_inner skips the core flash, the faction pop and the smoke body): a small spark
# burst and a short light, the hull's own spark colour
static func roll_end(fx, s, p: Vector3, inherited: Vector3) -> void:
	var L: float = s.hull.L
	var col: Color = _col(s, "spark", LOOK.core(s.faction))
	for k in 10:
		fx.spark(p, fx.now, 0.4, s.faction, 3.0, 0.04, maxf(L * 0.004, 0.03), inherited * 0.5 + fx.rdir() * L * 0.6, 1.2, 0.0, 0.0, fx.SparkRole.DEATH)
	# a short counted flash (the staging rule's core beat, small), refused in calm mode like every other
	if fx.flash_at(p, fx.now, L * 0.45, 40.0, 0.10):
		fx.light(p, fx.now, 0.10, 2.5, col, 1)
		var kind: int = fx.HOT_FLECK_SPRITE if s.faction in ["voidsworn", "corsair"] else SH.TICK_EMBER
		if s.faction != "ithar": fx.spr(p, fx.now, 0.12, col.lerp(Color.WHITE, 0.5), 2.0, L * 0.05, L * 0.12, kind)
		else: fx.rng.randf()
	note(s, "roll_end")


# Extra cosmetic shreds from the shared shard pool (fx.shd): no physics body, no new node, the same at every quality
# (Codex review of PR 1666: physical debris could allocate bodies on the break frame and showed nothing on Low).
static func spawn_shreds(fx, s, p: Vector3, vel: Vector3, n: int) -> void:
	var L: float = s.hull.L
	var base: Vector3 = vel + s.get_meta("death_velocity", Vector3.ZERO)
	for j in n:
		debris(fx, s, p, fx.now, 2.4, base + fx.rdir() * L * fx.rng.randf_range(0.25, 0.6), L * fx.rng.randf_range(0.015, 0.03), 0.5, 3.0, 0.25, 0.5)
	note(s, "shreds_%d" % n)


# Outward spray direction from a piece's torn bulkhead face (never firing back into intact hull plating).
static func _outward_dir(nd: Node3D, d: Vector3) -> Vector3:
	var tear: Vector3 = nd.get_meta("tear_n", Vector3.ZERO)
	if tear.length_squared() <= 1e-6:
		return d.normalized() if d.length_squared() > 1e-6 else Vector3.UP
	var nw: Vector3 = (nd.global_basis * tear).normalized()
	var out: Vector3 = d
	if out.dot(nw) < 0.0:
		out -= nw * (2.0 * out.dot(nw))
	out = (out * 0.65 + nw * 0.35)
	return out.normalized() if out.length_squared() > 1e-6 else nw


# Sunward: the hot iron seams tick and spit embers for 4 to 6 s after the split, cooling monotonically over time.
static func _embers(fx, s, nodes: Array, T: float) -> void:
	note(s, "embers")
	var n := 6
	var col: Color = _col(s, "spark", LOOK.core(s.faction))
	for j in n:
		if nodes.is_empty():
			break
		var ref := weakref(nodes[j % nodes.size()])
		var delay: float = 0.6 + fx.rng.randf_range(0.0, 5.0)
		var u := clampf((delay - 0.6) / 5.0, 0.0, 1.0)
		var decay := lerpf(1.0, 0.32, u)
		fx.later(T + delay, func l_ember() -> void:
			if not is_instance_valid(s): return
			var nd := ref.get_ref() as Node3D
			if not is_instance_valid(nd): return
			var p: Vector3 = nd.to_global(nd.get_meta("tear_site", Vector3.ZERO))
			var dir: Vector3 = _outward_dir(nd, fx.rdir())
			var L: float = float(s.hull.L)
			var size := maxf(L * 0.09 * lerpf(1.0, 0.55, u), 0.22)
			var life := lerpf(0.42, 0.24, u)
			var speed := L * 0.12 * lerpf(1.0, 0.50, u)
			BOOK.draw(fx, "lw_impact_embers", p, dir, fx.now, size, life, col, 2.6 * decay, dir * speed, 1.0, 1.0, 6.0, null))


# Navy: every window and light stays on through the tell, then all die on one frame as the hull breaks, like a tripped breaker
# (fx_death._update_dying reads death_blackout_at), a few frames before the pieces part.
static func _blackout(s, at: float) -> void:
	note(s, "blackout")
	s.set_meta("death_blackout_at", at)


# Hullbreakers: the two biggest pieces tug on two glowing cables for up to 0.45 s (capped to tight gap separation),
# the cables snap at the torn bulkhead anchors with sparks, scrap scatters, and two decaying cook-offs go off later.
static func _tether(fx, s, wreck: Dictionary, nodes: Array, T: float) -> void:
	note(s, "tether")
	wreck["tether_snapped"] = false
	if nodes.size() >= 2:
		var ra := weakref(nodes[0])
		var rb := weakref(nodes[1])
		var col: Color = _col(s, "rim", LOOK.core(s.faction))
		for j in 9:
			fx.later(T + j * 0.05, _cables.bind(fx, s, wreck, ra, rb, col, j, j == 8))
	spawn_shreds(fx, s, s.to_world(s.hull.c), Vector3.ZERO, 3)
	var cook_times := [2.4 + fx.rng.randf() * 0.6, 4.0 + fx.rng.randf() * 1.2]
	for ci in cook_times.size():
		var t: float = cook_times[ci]
		var late := ci > 0
		fx.later(T + t, func l_cookoff() -> void:
			if not is_instance_valid(s) or nodes.is_empty(): return
			var nd = nodes[posmod(int(t * 10.0), nodes.size())]
			if not is_instance_valid(nd): return
			var core = load("res://fx/layers/core.gd")
			var anchor: Vector3 = nd.to_global(nd.get_meta("tear_site", Vector3.ZERO))
			# The smoke guard measures this detached burst against the moving piece, not the old ship.
			var frame: Transform3D = nd.global_transform * Transform3D(Basis.IDENTITY, -Vector3(nd.get_meta("piece_cen", Vector3.ZERO)))
			# Ryan Dec 9 rule 2: late cook-off (+4..5 s) steps down in beat, duration, smoke scale and stays soft.
			var beat := 0.10 if late else 0.16
			var dur := 0.22 if late else 0.28
			var soft: bool = late or fx.reduce_flashing or not fx.flash_at(anchor, fx.now, s.hull.L * 0.08, 28.0, 0.16)
			core.soot_mantle(fx, s, anchor, Vector3.UP, fx.now, s.death_tier, soft, frame, beat, dur)
			core.death_body(fx, s, anchor, Vector3.UP, fx.now, s.death_tier, soft, frame, beat, dur)
			_wisp(fx, s, anchor, fx.now + 0.12, 1.0 if late else 1.4, s.hull.L * (0.08 if late else 0.12),
				Vector3.UP * s.hull.L * (0.035 if late else 0.05), 0.45 if late else 0.72, frame)
			note(s, "cookoff"))


# Pick up to two real bulkhead-anchored cable endpoint pairs between torn faces a and b within max_gap.
static func _tether_pairs(s, a: Node3D, b: Node3D, max_gap: float) -> Dictionary:
	var merid = load("res://fx/layers/meridian.gd")
	var sa: PackedVector3Array = merid._world_sites(a)
	var sb: PackedVector3Array = merid._world_sites(b)
	if not sa.is_empty() and not sb.is_empty():
		var opp: Dictionary = merid._closest_opposing_pairs(sa, sb, max_gap)
		var pairs: Array = opp["pairs"]
		var chosen: Array = []
		if pairs.size() >= 2:
			# Pick the closest pair plus the best spatially separated second pair so the two cables read distinctly.
			chosen.append([pairs[0]["a"], pairs[0]["b"]])
			var best_idx := 1
			var best_sep := -1.0
			for i in range(1, pairs.size()):
				var sep := (pairs[0]["a"] as Vector3).distance_to(pairs[i]["a"] as Vector3)
				if sep > best_sep:
					best_sep = sep
					best_idx = i
			chosen.append([pairs[best_idx]["a"], pairs[best_idx]["b"]])
		elif pairs.size() == 1:
			chosen.append([pairs[0]["a"], pairs[0]["b"]])
		return {
			"pairs": chosen,
			"snap_anchors": [sa[0], sb[0]] if chosen.is_empty() else [chosen[0][0], chosen[chosen.size() - 1][1]],
			"over_gap": chosen.is_empty() and float(opp["min_gap"]) > max_gap,
		}
	# Fallback for simple fixtures without arc_sites: anchor at tear_site (never offset outside piece bounds).
	var pa: Vector3 = a.to_global(a.get_meta("tear_site", Vector3.ZERO))
	var pb: Vector3 = b.to_global(b.get_meta("tear_site", Vector3.ZERO))
	var gap := pa.distance_to(pb)
	var within := gap >= 0.01 and gap <= max_gap
	return {
		"pairs": [[pa, pb]] if within else [],
		"snap_anchors": [pa, pb],
		"over_gap": gap > max_gap,
	}


static func _cables(fx, s, wreck: Dictionary, ra: WeakRef, rb: WeakRef, col: Color, step_idx: int, snap: bool) -> void:
	if not is_instance_valid(s) or bool(wreck.get("tether_snapped", false)):
		return
	var a := ra.get_ref() as Node3D
	var b := rb.get_ref() as Node3D
	if not is_instance_valid(a) or not is_instance_valid(b):
		return
	var L: float = s.hull.L
	var max_gap: float = maxf(float(s.hull.W) * CABLE_MAX_GAP_SHARE, 0.5)
	var info := _tether_pairs(s, a, b, max_gap)
	var pairs: Array = info["pairs"]
	var do_snap: bool = snap or bool(info["over_gap"])
	# Neon on PR 1666: the cables hold the two pieces back (their parting speed damped to 35%), and the snap lets them go
	_hold(wreck, a, not do_snap)
	_hold(wreck, b, not do_snap)
	var core = load("res://fx/layers/core.gd")
	var spark_col: Color = _col(s, "spark", col)
	if do_snap:
		wreck["tether_snapped"] = true
		var anchors: Array = info["snap_anchors"]
		for side_i in 2:
			var anchor_pt: Vector3 = anchors[mini(side_i, anchors.size() - 1)]
			var face_nd: Node3D = a if side_i == 0 else b
			# Issue 3376 + Ryan Dec 9 rule 3: anchor snap sparks on real torn bulkhead sites, never mid-air midpoint.
			for k in 2:
				var sd: Vector3 = _outward_dir(face_nd, fx.rdir())
				BOOK.draw(fx, "lw_impact_embers", anchor_pt, sd, fx.now, maxf(L * 0.14, 0.55), 0.38, spark_col, 2.8, sd * L * 0.32, 1.0, 1.0, 8.0, null)
			for k in 6:
				fx.rdir()
		note(s, "tether_snap")
		return
	var power := lerpf(3.2, 2.2, clampf(float(step_idx) / 8.0, 0.0, 1.0))
	for pair in pairs:
		var pa: Vector3 = pair[0]
		var pb: Vector3 = pair[1]
		if pa.distance_to(pb) < 0.01:
			continue
		# Issue 3376 (RULEBOOK 6.9a): authored Blender braided tether cable flipbook replacing RIBBON k==0 lines.
		core.span_card(fx, null, pa, pb, fx.now, 0.08, maxf(L * 0.028, 0.16), "death_cable", s.faction, power, null, core.FLAME)


# A tethered piece's parting speed: held at 35% of what it had (kept in meta "tether_v"), then given back on the snap.
# Works on a physics piece (RigidBody3D) and on a kinematic one (its wreck "fires" entry).
static func _hold(wreck: Dictionary, nd: Node3D, held: bool) -> void:
	var rb := nd as RigidBody3D
	var entry: Dictionary = {}
	for f in wreck.get("fires", []):
		if f.get("node") == nd and f.has("vel"):
			entry = f
			break
	var v: Vector3 = rb.linear_velocity if rb != null else (entry.get("vel", Vector3.ZERO) as Vector3)
	if not nd.has_meta("tether_v"):
		if not held: return
		nd.set_meta("tether_v", v)
	var free_v: Vector3 = nd.get_meta("tether_v")
	var out: Vector3 = free_v * 0.35 if held else free_v
	if not held: nd.remove_meta("tether_v")
	if rb != null: rb.linear_velocity = out
	elif not entry.is_empty(): entry["vel"] = out


# Eclipse: the violet core gutters and snaps inward, a tight dark implosion (the scene dim stays in fx_death, Eclipse only).
static func _implode(fx, s, center: Vector3, T: float) -> void:
	note(s, "implode")
	var L: float = s.hull.L
	var at := T + 0.25
	# Preserve the old 10 direction draws so downstream scatter stays seeded, and draw authored Blender death_implode.
	for j in 10:
		fx.rdir()
	var frame: Transform3D = s.xf()
	var core = load("res://fx/layers/core.gd")
	var anchor: Array = s.get_meta("death_break_anchor", [])
	var na: Node3D = (anchor[0] as WeakRef).get_ref() as Node3D if (anchor.size() >= 4 and anchor[0] is WeakRef) else null
	var nb: Node3D = (anchor[2] as WeakRef).get_ref() as Node3D if (anchor.size() >= 4 and anchor[2] is WeakRef) else null
	if is_instance_valid(na):
		var la: Vector3 = anchor[1]
		var lb: Vector3 = anchor[3]
		var pa: Vector3 = na.to_global(la)
		var pb: Vector3 = nb.to_global(lb) if is_instance_valid(nb) else pa
		var use_mid: bool = is_instance_valid(nb) and pa.distance_to(pb) <= L * 0.14
		var origin: Vector3 = pa.lerp(pb, 0.5) if use_mid else pa
		var piece_frame: Transform3D = na.global_transform * Transform3D(Basis.IDENTITY, -(na.get_meta("piece_cen", Vector3.ZERO) as Vector3))
		var imp: MeshInstance3D = core.implode_card(fx, s, origin, at, 0.38, L * 0.52, s.faction, piece_frame)
		var blend := 0.5 if use_mid else 0.0
		var gap_cap := float(s.hull.W) * CABLE_MAX_GAP_SHARE
		if imp != null:
			_death()._track_on_break(fx, imp, na, la, nb, lb, blend, at, 0.38, gap_cap)
		var tail_soot: MeshInstance3D = core.soot_mantle(fx, s, origin, Vector3.UP,
			at + 0.25, s.death_tier, true, piece_frame, 0.14, 0.30, s.faction, false, Vector3.ZERO)
		if tail_soot != null:
			_death()._track_on_break(fx, tail_soot, na, la, nb, lb, blend, at + 0.25,
				float((tail_soot.material_override as ShaderMaterial).get_shader_parameter("lifetime")), gap_cap)
		var tail: MeshInstance3D = core.death_body(fx, s, origin, Vector3.UP,
			at + 0.25, s.death_tier, true, piece_frame, 0.14, 0.30, s.faction, false, Vector3.ZERO)
		if tail != null:
			_death()._track_on_break(fx, tail, na, la, nb, lb, blend, at + 0.25, 0.30, gap_cap)
		return
	var contact: Dictionary = s.hull.contact_surface(frame.affine_inverse() * center, Vector3.UP, true)
	var origin: Vector3 = frame * contact.p if not contact.is_empty() else center
	core.implode_card(fx, s if not contact.is_empty() else null, origin, at, 0.38, L * 0.52, s.faction, frame)
	if not contact.is_empty():
		core.soot_mantle(fx, s, origin, frame.basis * contact.n,
			at + 0.25, s.death_tier, true, frame, 0.14, 0.30)
		core.death_body(fx, s, origin, frame.basis * contact.n,
			at + 0.25, s.death_tier, true, frame, 0.14, 0.30)


# Chorus: two or three slow chitin twitches after the break (a piece jerks a little about a random axis), decaying over time.
static func _twitch(fx, s, nodes: Array, T: float) -> void:
	note(s, "twitch")
	var n := 2 + posmod(hash(str(s.id)), 2)
	for j in n:
		if nodes.is_empty():
			break
		var ref := weakref(nodes[j % nodes.size()])
		var axis: Vector3 = fx.rdir()
		var u := clampf(float(j) / float(maxi(n - 1, 1)), 0.0, 1.0)
		var decay := lerpf(1.0, 0.42, u)
		fx.later(T + 1.2 + j * 1.3 + fx.rng.randf() * 0.4, func l_twitch() -> void:
			if not is_instance_valid(s): return
			var nd := ref.get_ref() as Node3D
			if not is_instance_valid(nd): return
			# eased over about 0.25 s (Neon on PR 1666): a slow organic spasm, decaying across late twitches (Ryan Dec 9 rule 2)
			for k in 8:
				var w := smoothstep(0.0, 1.0, float(k + 1) / 8.0) - smoothstep(0.0, 1.0, float(k) / 8.0)
				fx.later(fx.now + k * 0.032, func l_twitch_step() -> void:
					if not is_instance_valid(s): return
					var nd2 := ref.get_ref() as Node3D
					if is_instance_valid(nd2):
						nd2.rotate(axis, 0.07 * decay * w)
						note(s, "twitch_step"))
			if s.has_meta("death_rupture"):
				var face: Array = nd.get_meta("rupture_face", [])
				var debris = _death().LAYERS.mod("debris")
				if debris != null and face.size() == 2:
					debris.organic_jet(fx, s.get_meta("death_rupture"), nd.to_global(face[0]),
						(nd.global_basis * (face[1] as Vector3)).normalized(), fx.now, s.hull.L * 0.065 * decay,
						0.24 * lerpf(1.0, 0.65, u), "twitch", nd)
			else:
				fx.spr(nd.global_position, fx.now, 1.6 * lerpf(1.0, 0.65, u), LOOK.ichor(s.faction), 0.3 * decay,
					s.hull.L * 0.02 * decay, s.hull.L * 0.1 * decay, 20, Vector3.UP * s.hull.L * 0.04 * decay, 0.6))


# The cooling battlefield (issue 1587 section 4 + Ryan Dec 9 rule 2): 2 or 3 quiet pops on the wreck between AFTER_FROM
# and AFTER_TO seconds after the break, stepping down monotonically in brightness, scale and vent density as the wreck cools.
static func _afterlife(fx, s, nodes: Array, T: float) -> void:
	var n := 2 + posmod(hash(str(s.id)) >> 3, 2)
	var ember: bool = s.faction not in ["ithar", "chorus"]
	for j in n:
		if nodes.is_empty():
			break
		var ref := weakref(nodes[(j * 3) % nodes.size()])
		var at := T + lerpf(AFTER_FROM, AFTER_TO, (float(j) + fx.rng.randf() * 0.8) / float(n))
		var u := clampf((at - T - AFTER_FROM) / maxf(AFTER_TO - AFTER_FROM, 0.01), 0.0, 1.0)
		var decay := lerpf(0.65, 0.22, u)
		fx.later(at, func l_after() -> void:
			if not is_instance_valid(s): return
			var nd := ref.get_ref() as Node3D
			if not is_instance_valid(nd): return
			var p: Vector3 = nd.to_global(nd.get_meta("tear_site", Vector3.ZERO))
			var L: float = s.hull.L
			if ember and j % 2 == 0:
				var ecol: Color = _col(s, "spark", LOOK.core(s.faction))
				var ed: Vector3 = _outward_dir(nd, fx.rdir())
				BOOK.draw(fx, "lw_impact_embers", p, ed, fx.now, maxf(L * 0.08 * lerpf(0.85, 0.45, u), 0.18),
					lerpf(0.36, 0.20, u), ecol, 2.2 * decay, ed * L * 0.06 * lerpf(0.85, 0.45, u), 1.0, 1.0, 5.0, null)
			else:
				var frame := nd.global_transform * Transform3D(Basis.IDENTITY, -Vector3(nd.get_meta("piece_cen", Vector3.ZERO)))
				_wisp(fx, s, p, fx.now, lerpf(0.90, 0.55, u), L * 0.025 * lerpf(1.0, 0.55, u),
					Vector3.UP * L * 0.04 * lerpf(1.0, 0.55, u), 0.22 * lerpf(1.0, 0.40, u), frame)
			note(s, "after"))
	note(s, "after_%d" % n)


# A small hull's compact faction pop (ARCH_POP).
static func _mini_pop(fx, s, p: Vector3, T: float) -> void:
	var L: float = s.hull.L
	note(s, "mini_" + str(s.faction))
	var core = load("res://fx/layers/core.gd")
	var scol: Color = _col(s, "spark", LOOK.core(s.faction))
	match s.faction:
		"hegemony":
			# Ryan Dec 9 rule 3: never shoot unanchored mid-air arc tips into empty space; use Meridian's anchored pop
			# or clamp fallback endpoints onto real hull plating.
			var merid = load("res://fx/layers/meridian.gd")
			if merid.active(s):
				merid.pop(fx, s, p, Vector3.UP, T, fx.reduce_flashing, null, 0.65)
				for j in 2: fx.rdir()
			else:
				var h = s.hull
				var xf_s: Transform3D = s.xf()
				for j in 2:
					var d: Vector3 = fx.rdir()
					var hit: Dictionary = h.contact_surface(xf_s.affine_inverse() * p, xf_s.basis.inverse() * d, true)
					var q: Vector3 = xf_s * (hit["p"] as Vector3) if not hit.is_empty() else p
					if p.distance_to(q) >= 1e-3 and p.distance_to(q) <= maxf(float(h.W) * 0.65, 0.5):
						core.span_card(fx, null, p, q, T + j * 0.06, 0.18, maxf(L * 0.045, 0.18), "death_arc", s.faction, 3.4 - 0.6 * float(j))
		"ithar":
			var d: Vector3 = fx.rdir()
			BOOK.draw(fx, "lw_impact_shards", p, d, T, maxf(L * 0.24, 0.55), 0.50, scol, 2.6, d * L * 0.5, 1.0, 1.0, 8.0, null)
		"chorus":
			fx.spr(p, T, 0.9, LOOK.ichor(s.faction), 0.6, L * 0.08, L * 0.3, 20, Vector3.ZERO, 0.5)
		"voidsworn":
			BOOK.draw(fx, "lw_impact_embers", p, Vector3.UP, T, maxf(L * 0.16, 0.42), 0.40, scol, 2.4, Vector3.UP * L * 0.15, 1.0, 1.0, 6.0, null)
		"corsair":
			spawn_shreds(fx, s, p, Vector3.ZERO, 1)
		"deathless":
			_implode(fx, s, p, T - 0.25)
