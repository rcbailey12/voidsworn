extends RefCounted
# Issue 1586 (Neon's Nov 21-22 death and hull FX audit): more death variety without per-ship bakes. A death is now
# faction tell x kill cause x hull tier archetype x what stays after. fx_death.gd keeps the break itself; this file adds the
# one-shot beats on top. Since issue 3887 every drawn piece is an authored flipbook (piece(), below) or the shared authored
# debris and gas; code only places, moves, sizes and times them (RULEBOOK 6.9a). View only: the rules never see any of it.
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
const SH := preload("res://fx/fx_shaders.gd")
const BOOK := preload("res://fx/layers/book.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")
const DEATH_VFX := preload("res://fx/fx_death_vfx.gd")

# ---------------------------------------------------------------- authored pieces (issue 3887, RULEBOOK 6.9a, R492)
# Every thrown spark, mote, cable, glow and late arc that a death draws (this file and fx_death.gd) is an authored Blender
# flipbook from the weapon layer bakes (tools/blender/vfx/weapon_layers: impact.py, muzzle.py, shield.py, wave2.py; packed
# under fx/atlases/weapons), tinted with the faction's own death colour from faction_looks.json, or the Chorus ichor and
# Meridian busbar bakes. No pooled sprite, ribbon or analytic spark streak is drawn here: code only places, points, sizes and
# times the pieces. piece() logs each one in fx.dstate["death_pieces"] for fx/test/death_authored_3887_check.gd.
const THREAD_KIND := {"voidsworn": "lw_impact_threads_macro", "corsair": "lw_impact_threads_rockets",
	"hegemony": "lw_impact_threads_gauss", "ithar": "lw_impact_glints", "deathless": "lw_impact_threads_lance", "chorus": ""}
# A late arc that stays on one torn face: a branching tree crawling over the bulkhead from a real site (shield.py's trees,
# the Glasswright star tree; the Chorus gets curled lance threads, a wet nerve twitch rather than lightning).
const ARC_KIND := {"voidsworn": "lw_shield_arc_shell", "corsair": "lw_shield_arc_torp", "hegemony": "lw_shield_arc_gauss",
	"ithar": "lw_shield_arc_star", "deathless": "lw_shield_arc_gauss", "chorus": "lw_impact_threads_lance"}
const EMBER_KIND := "lw_impact_embers"           # soft cooling points drifting out on curved paths
const GATHER_KIND := "lw_muzzle_gather_lance"    # tilted hoops closing on a focus, motes spiralling in: the implosion
const CABLE_KIND := "lw_impact_threads_gauss"    # the tightest curved thread cone: one taut, fraying tether strand
const POP_KIND := "lw_muzzle_pop"                # a tight white-hot pop: a blink, a flash fleck
const GLOW_KIND := "lw_muzzle_heat"              # a soft heat glow disc that cools and shrinks: a held light
# impact.py: a thread or point spray's root sits at (0, -0.55) of the 4 unit tile and book.draw carries the card's centre
# 0.42 of its size up the axis, so the root lands this share of the size up the axis from the point passed.
const ROOT_SHARE := 0.42 - 0.55 / 4.0
const REACH_SHARE := 0.62    # the longest baked thread's reach past its root, as a share of the card (2.6 - 0.55 of 4)
const TREE_SHARE := 0.34     # a shield tree's longest arm from its root (reach 1.35 of the 4 unit tile)
const GATHER_SHARE := 0.42   # the gather's hoops and motes start this share of the card out from the focus
# Ryan, Dec 9 2026 18:52 UTC, the three late-aftermath rules:
#   1 gap cap: a cross-gap cable or arc spans at most GAP_CAP_SHARE of the hull's beam (meridian.gd TICK_GAP_MAX_SHARE),
#     then the effect moves onto the torn faces (same-face trees, face-anchored sparks), never stretched over a wide gap.
#   2 monotonic decay: late() steps every post-split tick, spark, vent and flare down in brightness, count and size
#     with time since the split, so nothing 3.5 to 4 s later fires at split brightness.
#   3 anchored: every late piece starts on a real site (a torn face's edge sites, tear_site, a hull ray), never mid-gap.
const GAP_CAP_SHARE := 0.82
const COOL_FROM := 0.35      # full heat for this long after the split...
const COOL_HALF := 1.6       # ...then it halves every this many seconds...
const COOL_FLOOR := 0.18     # ...to this floor
const LOG_CAP := 512
const ARCH_TORCH := 0      # about 25%: the drive over-flares for 0.6 s and drives the hull into an arcing spiral
const ARCH_SNAP := 1       # about 30%: a sharp mid-hull flash and 2 or 3 spinning pieces thrown clean apart
const ARCH_ROLL := 2       # about 25%: a hard roll, a bright flank vent jet, a dead tumble, no big fireball
const ARCH_POP := 3        # about 20%: a compact faction pop
const ARCH_NAMES := ["torch", "snap", "roll", "pop"]
const AFTER_FROM := 3.0    # the afterlife's quiet pops: from this many seconds after the break...
const AFTER_TO := 10.0     # ...to this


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


# Rule 2: how hot the wreck still is `dt` seconds after the split (1 at the split, stepping down to COOL_FLOOR).
static func late(dt: float) -> float:
	if dt <= COOL_FROM: return 1.0
	return maxf(pow(0.5, (dt - COOL_FROM) / COOL_HALF), COOL_FLOOR)


# Seconds since this ship's split (0 before it).
static func since_split(fx, s) -> float:
	var at: float = float(s.get_meta("death_split", fx.now)) if s is Object and is_instance_valid(s) else fx.now
	return maxf(float(fx.now) - at, 0.0)


# Rule 1: the widest gap a cross-gap piece may span on this hull.
static func gap_cap(s) -> float:
	return GAP_CAP_SHARE * float(s.hull.W)


# Spend `n` draws of the shared effects stream: a replaced code shape made these, and the rest of the death keeps its rolls.
static func burn(fx, n: int) -> void:
	for i in n:
		fx.rng.randf()


# One authored piece (see the block at the top). `p` is the anchor: for a spray (directional 1) the baked root is put on
# it, for a centred piece (directional 0) the card's centre. `size` is in world units. `src` is the ship for a piece on its
# plating and null for one between drifting pieces (it books no spawn against the old hull). The draw runs on a private seed
# and puts the shared stream back, so pieces never move the death's other rolls. Returns true when a piece was queued.
static func piece(fx, src, role: String, kind: String, p: Vector3, axis: Vector3, at: float, size: float, life: float,
		col: Color, power := 1.0, vel := Vector3.ZERO, directional := 1.0, extra := {}) -> bool:
	if kind == "" or not p.is_finite() or not axis.is_finite() or size <= 1e-4 or life <= 0.0 or col.a <= 0.0:
		return false
	var ax := axis.normalized() if axis.length_squared() > 1e-8 else Vector3.UP
	var u: float = maxf(float(fx.unit), 1e-4)
	var root := ROOT_SHARE if directional > 0.0 and not kind.begins_with("lw_shield_arc") else (0.42 if directional > 0.0 else 0.0)
	var centre_p := p - ax * size * root
	var strength := power * (0.65 if fx.reduce_flashing else 1.0)
	# Setting seed resets the state and stays set, so both go back after (death_picture_seed hashes fx.rng.seed).
	var keep_seed: int = fx.rng.seed
	var keep: int = fx.rng.state
	fx.rng.seed = hash(Vector4(p.x, p.y, p.z, at)) ^ hash(role)
	var ok := false
	if kind.begins_with("lw_shield_arc"):
		ok = load("res://fx/layers/shield.gd").draw_emissive(fx, kind, centre_p, ax, at, size / u, life, col, strength, vel,
			1.0, directional, 2.0, src)
	else:
		ok = BOOK.draw(fx, kind, centre_p, ax, at, size / u, life, col, strength, vel, 1.0, directional, 2.0, src)
	fx.rng.seed = keep_seed
	fx.rng.state = keep
	var row := {"role": role, "kind": kind, "at": at, "p": p, "axis": ax, "size": size, "life": life, "power": strength,
		"col": col, "ok": ok, "ship": str(src.id) if src is Object and is_instance_valid(src) else ""}
	row.merge(extra)
	log_piece(fx, row)
	return ok


static func log_piece(fx, row: Dictionary) -> void:
	var log: Array = fx.dstate.get("death_pieces", [])
	log.append(row)
	if log.size() > LOG_CAP: log.pop_front()
	fx.dstate["death_pieces"] = log


# A faction's spark spray as one authored thread piece, rooted on `p` and thrown along `axis`, reaching about `reach`
# world units. The Chorus throws no sparks (it tears: wet flecks come from debris()); glass throws no death sparks.
static func sparks(fx, s, role: String, p: Vector3, axis: Vector3, at: float, reach: float, life: float, power := 1.6,
		vel := Vector3.ZERO, src = null, extra := {}) -> bool:
	var tint: Color = fx.spark_colour(s.faction, fx.SparkRole.DEATH)
	if tint.a <= 0.0 or s.faction == "ithar": return false   # glass throws no death sparks (fx.spark's own rule)
	return piece(fx, src, role, str(THREAD_KIND.get(s.faction, "lw_impact_threads_macro")), p, axis, at,
		maxf(reach, 1e-3) / REACH_SHARE, life, tint, power, vel, 1.0, extra)


# The nearest real torn-face sites of two pieces (world), [a, b, gap] for the closest pair within `cap` (or the closest
# pair at all when cap <= 0), empty without sites. Reads fx_death's "face_sites" (or the Meridian "arc_sites").
static func face_pair(a: Node3D, b: Node3D, cap: float, slot := 0) -> Array:
	var sa := face_sites(a)
	var sb := face_sites(b)
	if sa.is_empty() or sb.is_empty(): return []
	var opp: Dictionary = MERIDIAN._closest_opposing_pairs(sa, sb, cap if cap > 0.0 else INF)
	var pairs: Array = opp["pairs"]
	if pairs.is_empty(): return []
	var pick: Dictionary = pairs[mini(slot, pairs.size() - 1)]
	return [pick["a"], pick["b"], float(pick["dist"])]


# A piece's real torn-face sites in the world (edge points of its own cut), or its tear_site alone.
static func face_sites(nd: Node3D) -> PackedVector3Array:
	var raw: PackedVector3Array = nd.get_meta("face_sites", nd.get_meta("arc_sites", PackedVector3Array()))
	var out := PackedVector3Array()
	for q in raw:
		if q.is_finite(): out.append(nd.to_global(q))
	if out.is_empty() and nd.has_meta("tear_site"):
		out.append(nd.to_global(nd.get_meta("tear_site")))
	return out


# A torn face's outward normal (world), toward the gap: the piece's tear_n, else from its centre out through the site.
static func face_normal(nd: Node3D, site: Vector3) -> Vector3:
	var tn: Vector3 = nd.get_meta("tear_n", Vector3.ZERO)
	if tn.length_squared() > 1e-6: return (nd.global_basis * tn).normalized()
	var d := site - nd.global_position
	return d.normalized() if d.length_squared() > 1e-8 else Vector3.UP


# A piece's world frame for guards that measure a burst against the moving piece.
static func piece_frame(nd: Node3D) -> Transform3D:
	return nd.global_transform * Transform3D(Basis.IDENTITY, -Vector3(nd.get_meta("piece_cen", Vector3.ZERO)))


# Issue 3887: one strike of a non-Meridian arc death's busbar arcs across a fresh break (fx_death _arc_strike_inner; the
# Meridian set draws its own split discharge). Was a code zig-zag ribbon between two random face points at any distance.
# Rule 1: a pair wider than gap_cap is swapped for the nearest opposing pair inside it, and with none the strike stays on
# face A as a same-face tree. Rule 3: every root is a real torn-face site. Hegemony hulls use the authored Meridian busbar
# arc pinned end to end (meridian.gd arc and fork); other factions get their own tinted branching tree from each face, its
# arms running along the gap to meet the other's mid-way. Draws nothing from the shared stream. Returns [a, b, mode].
static func arc_jump(fx, s, na: Node3D, nb: Node3D, a: Vector3, b: Vector3) -> Array:
	var keep: int = fx.rng.state
	var cap := gap_cap(s)
	var d := a.distance_to(b)
	var mode := "cross_gap"
	if d > cap:
		var pr := face_pair(na, nb, cap)
		if pr.is_empty():
			mode = "same_face"
		else:
			a = pr[0]
			b = pr[1]
			d = pr[2]
	var col: Color = _col(s, "spark", LOOK.core(s.faction))
	var L: float = s.hull.L
	var W: float = s.hull.W
	var kind := str(ARC_KIND.get(s.faction, "lw_shield_arc_shell"))
	var extra := {"mode": mode, "gap": d, "cap": cap, "anchored": true, "a": a, "b": b}
	if mode == "cross_gap" and s.faction == "hegemony" and MERIDIAN.ready():
		MERIDIAN.arc(fx, s, a, b)
		var row := {"role": "arc_jump", "kind": "meridian_arc", "at": fx.now, "p": (a + b) * 0.5, "axis": (b - a).normalized(),
			"size": d / MERIDIAN.ARC_REACH, "life": MERIDIAN.life("arc"), "power": 1.65, "ship": str(s.id)}
		row.merge(extra)
		log_piece(fx, row)
	elif mode == "cross_gap":
		var gd := (b - a) / maxf(d, 1e-4)
		var tangent := gd.cross(Vector3.UP)
		tangent = tangent.normalized() if tangent.length_squared() > 1e-6 else gd.cross(Vector3.RIGHT).normalized()
		var size := clampf(d * 0.5, W * 0.04, cap * 0.5) / TREE_SHARE
		for end in 2:
			piece(fx, null, "arc_jump", kind, a if end == 0 else b, tangent, fx.now + 0.01 * end, size, 0.2, col, 2.2,
				Vector3.ZERO, 1.0, extra)
	else:
		piece(fx, null, "arc_jump", kind, a, face_normal(na, a), fx.now, W * 0.28 / TREE_SHARE, 0.2, col, 1.8,
			Vector3.ZERO, 1.0, extra)
	load("res://fx/layers/flash.gd").contact_pop(fx, a, face_normal(na, a), fx.now, 0.12, col, 2.4, L * 0.03, 8.0, null)
	fx.rng.state = keep
	return [a, b, mode]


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
	# issue 3887: the spall is one authored thread spray rooted on the puncture (was 8 analytic spark streaks)
	sparks(fx, s, "flay_spall", p, away, fx.now, L * 0.28, 0.42, 1.8, Vector3.ZERO, s)
	burn(fx, 8 * 5)   # the old streaks' rolls: start, life, cone (2) and speed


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
	if not wet:
		# issue 3887: the crush throws authored thread sprays along the plating (was 26 analytic spark streaks), rooted on
		# the struck point; the same rolls are spent so the wreck's spin and chips roll as before
		var side := dw.cross(Vector3.UP if absf(dw.y) < 0.9 else Vector3.RIGHT).normalized()
		for j in 3:
			var along := (side.rotated(dw, TAU * float(j) / 3.0) * 0.85 - dw * 0.25).normalized()
			sparks(fx, s, "ram_crush", p, along, T + 0.04 * j, L * 0.32, 0.45, 1.9, Vector3.ZERO, s)
	for j in 26:
		var d: Vector3 = fx.rdir()
		d = (d - dw * d.dot(dw) * 0.8).normalized()
		if wet:   # the Chorus tears, it does not spark: wet flecks along the hide
			if j % 2 == 0:
				debris(fx, s, p, T + fx.rng.randf() * 0.12, 0.5, d * L * fx.rng.randf_range(0.2, 0.5), L * 0.018, 0.0)
			continue
		burn(fx, 3)   # the old streak's start, life and speed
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
	var span: float = maxf(cut_at, 0.6)
	fx.light(p, T + 0.1, span, 3.0, gold, 1)
	# issue 3887: the flare is an authored heat glow on the edge and the spall three thread sprays streaming sunward from
	# it (was a pooled glow sprite and 14 analytic streaks)
	var n_edge: Vector3 = s.dir_world(edge.get("n", dl)) if edge.has("n") else to_sun
	piece(fx, s, "tidal_flare", GLOW_KIND, p, n_edge, T + 0.1, L * 0.24, span, gold, 1.2, Vector3.ZERO, 0.0)
	for j in 3:
		sparks(fx, s, "tidal_spall", p, to_sun, T + 0.1 + span * float(j) / 3.0, L * 0.36, 0.6, 1.5, Vector3.ZERO, s)
	burn(fx, 1 + 14 * 2)   # the old sprite's seed and the old streaks' cones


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
		var ln: Vector3 = c["n"]
		var last := 0.6 + 1.4 * float(i) / 5.0
		# issue 3887: each corridor light is an authored heat glow (steady) or pop (a stutter blink) on the plating, was a
		# pooled glow sprite
		if fx.reduce_flashing:
			# Reduced Flashing (Neon on PR 1666): no 5 to 11 Hz stutter; each light holds, then fades once over 1.5 s
			piece(fx, null, "corridor_glow", GLOW_KIND, node.global_transform * lp, node.global_basis * ln, fx.now,
				h.L * 0.018, last + 1.5, col, 0.7, Vector3.ZERO, 0.0)
			burn(fx, 1)
			continue
		var t := 0.0
		while t < last:
			var on: float = 0.05 + fx.rng.randf() * 0.12
			var fade := 1.0 - 0.5 * t / last   # each stutter dims as the light dies (rule 2)
			fx.later(fx.now + t, func l_corridor() -> void:
				var nd := ref.get_ref() as Node3D
				if is_instance_valid(nd):
					piece(fx, null, "corridor_blink", POP_KIND, nd.global_transform * lp, nd.global_basis * ln, fx.now,
						h.L * 0.016, on, col, 0.9 * fade, Vector3.ZERO, 0.0)
					burn(fx, 1))
			t += on + 0.04 + fx.rng.randf() * 0.18
	note(s, "corridors")


static func _beacon(fx, s, ref: WeakRef) -> void:
	var node := ref.get_ref() as Node3D
	if not is_instance_valid(node):
		return
	var h = s.hull
	var top: Dictionary = h.ray(h.c + Vector3.UP * (h.H + h.L * 0.2), Vector3.DOWN)
	var p: Vector3 = node.global_transform * (top.get("p", h.c) as Vector3)
	var n: Vector3 = node.global_basis * (top.get("n", Vector3.UP) as Vector3)
	var col: Color = s.fac.damage_glow
	# issue 3887: the beacon is an authored pop (a blink) or heat glow (a slow soft pulse) on the top plating
	var blink: int = s.get_meta("death_beacon_n", 0)
	s.set_meta("death_beacon_n", blink + 1)
	var fade := maxf(1.0 - 0.12 * float(blink), 0.4)   # the emergency cell runs down (rule 2)
	if fx.reduce_flashing:
		piece(fx, null, "beacon", GLOW_KIND, p, n, fx.now, h.L * 0.024, 0.9, col, 0.6 * fade, Vector3.ZERO, 0.0)
	else:
		piece(fx, null, "beacon", POP_KIND, p, n, fx.now, h.L * 0.026, 0.22, col, 1.4 * fade, Vector3.ZERO, 0.0)
	burn(fx, 1)
	note(s, "beacon")


# A strike craft's loss: a 0.35 s smoky corkscrew from where it was hit and two small faction flecks.
static func corkscrew(fx, s, p: Vector3, frame: Transform3D) -> void:
	note(s, "corkscrew")
	var L: float = maxf(s.hull.L, 0.5)
	var fwd: Vector3 = frame.basis.x.normalized()
	var side: Vector3 = frame.basis.z.normalized()
	var up: Vector3 = frame.basis.y.normalized()
	var life := 0.6
	for j in 6:
		var u := float(j) / 5.0
		var a := u * TAU * 1.5
		var trail: Vector3 = fwd * L * 0.6 * u - up * L * 0.5 * u * u + (side * cos(a) + up * sin(a)) * L * 0.12
		# Build the trail through drift. Every wisp is born at the craft, not already out on the corkscrew.
		var vel := fwd * L * 0.1 + trail / life
		_wisp(fx, s, p, fx.now + u * 0.35, life, L * 0.14, vel, 0.4, frame)
	for j in 2:
		debris(fx, s, p, fx.now, 1.2, (fwd + fx.rdir() * 0.6).normalized() * L * 0.8, L * 0.04, 0.4, 6.0, 0.3, 0.6)
		var fleck: Vector3 = fx.rdir()
		# issue 3887: the faction fleck is an authored thread spray from the craft (was an analytic streak)
		sparks(fx, s, "corkscrew_fleck", p, fleck, fx.now, L * 0.25, 0.35, 1.2, Vector3.ZERO, s)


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
	# issue 3887: two authored thread sprays off the dying hull (was 10 analytic streaks), carried on its drift
	for k in 2:
		var d: Vector3 = (Vector3.UP if k == 0 else -Vector3.UP).lerp(inherited.normalized() if inherited.length_squared() > 1e-6 else Vector3.RIGHT, 0.4)
		sparks(fx, s, "roll_end", p, d, fx.now, L * 0.3, 0.4, 1.6, inherited * 0.5, s)
	burn(fx, 10 * 2)   # the old streaks' directions
	# a short counted flash (the staging rule's core beat, small), refused in calm mode like every other
	if fx.flash_at(p, fx.now, L * 0.45, 40.0, 0.10):
		fx.light(p, fx.now, 0.10, 2.5, col, 1)
		# the hot fleck is an authored pop (was a pooled fleck sprite); the Glasswrights keep none
		if s.faction != "ithar":
			piece(fx, s, "roll_end_fleck", POP_KIND, p, Vector3.UP, fx.now, L * 0.2, 0.12, col.lerp(Color.WHITE, 0.5), 2.0,
				Vector3.ZERO, 0.0)
		fx.rng.randf()
	note(s, "roll_end")


# Extra cosmetic shreds from the shared shard pool (fx.shd): no physics body, no new node, the same at every quality
# (Codex review of PR 1666: physical debris could allocate bodies on the break frame and showed nothing on Low).
static func spawn_shreds(fx, s, p: Vector3, vel: Vector3, n: int) -> void:
	var L: float = s.hull.L
	var base: Vector3 = vel + s.get_meta("death_velocity", Vector3.ZERO)
	for j in n:
		debris(fx, s, p, fx.now, 2.4, base + fx.rdir() * L * fx.rng.randf_range(0.25, 0.6), L * fx.rng.randf_range(0.015, 0.03), 0.5, 3.0, 0.25, 0.5)
	note(s, "shreds_%d" % n)


# Sunward: the hot iron seams tick and spit embers for 4 to 6 s after the split.
# Issue 3887: each tick is one authored ember spray rooted on a real torn-face site and thrown out of the face, and the
# ticks come in time order with their size, power and life stepping down as the iron cools (Ryan's rule 2: they used to
# fire at split brightness up to 5.6 s late, in random order).
static func _embers(fx, s, nodes: Array, T: float) -> void:
	note(s, "embers")
	var n := 6
	var times: Array = []
	for j in n:
		times.append(0.6 + fx.rng.randf_range(0.0, 5.0))
	times.sort()
	for j in n:
		if nodes.is_empty():
			break
		var ref := weakref(nodes[j % nodes.size()])
		var slot := j
		fx.later(T + float(times[j]), func l_ember() -> void:
			var nd := ref.get_ref() as Node3D
			if not is_instance_valid(nd): return
			var sites := face_sites(nd)
			if sites.is_empty(): return
			var p: Vector3 = sites[slot % sites.size()]
			var k := late(since_split(fx, s))
			var L: float = s.hull.L
			piece(fx, null, "ember_tick", EMBER_KIND, p, face_normal(nd, p), fx.now, L * 0.15 * (0.5 + 0.5 * k),
				0.5 * (0.6 + 0.4 * k), fx.spark_colour(s.faction, fx.SparkRole.DEATH), 1.5 * k, Vector3.ZERO, 1.0,
				{"cool": k, "dt": since_split(fx, s), "anchored": true})
			burn(fx, 3 * 2))


# Navy: every window and light stays on through the tell, then all die on one frame as the hull breaks, like a tripped breaker
# (fx_death._update_dying reads death_blackout_at), a few frames before the pieces part.
static func _blackout(s, at: float) -> void:
	note(s, "blackout")
	s.set_meta("death_blackout_at", at)


# Hullbreakers: the two biggest pieces tug on two glowing cables for 0.45 s, the cables snap with a jolt of sparks, scrap
# canisters scatter, and two uneven cook-offs go off later.
static func _tether(fx, s, wreck: Dictionary, nodes: Array, T: float) -> void:
	note(s, "tether")
	if nodes.size() >= 2:
		var ra := weakref(nodes[0])
		var rb := weakref(nodes[1])
		var col: Color = _col(s, "rim", LOOK.core(s.faction))
		for j in 9:
			fx.later(T + j * 0.05, _cables.bind(fx, s, wreck, ra, rb, col, j == 8))
	spawn_shreds(fx, s, s.to_world(s.hull.c), Vector3.ZERO, 3)
	var cook := [2.4 + fx.rng.randf() * 0.6, 4.0 + fx.rng.randf() * 1.2]
	for ci in cook.size():
		var t: float = cook[ci]
		fx.later(T + t, func l_cookoff() -> void:
			if nodes.is_empty(): return
			var nd = nodes[posmod(int(t * 10.0), nodes.size())]
			if not is_instance_valid(nd): return
			var core = load("res://fx/layers/core.gd")
			var anchor: Vector3 = nd.to_global(nd.get_meta("tear_site", Vector3.ZERO))
			# The smoke guard measures this detached burst against the moving piece, not the old ship.
			var frame: Transform3D = nd.global_transform * Transform3D(Basis.IDENTITY, -Vector3(nd.get_meta("piece_cen", Vector3.ZERO)))
			# issue 3887 (rule 2): the cook-offs step down with the wreck's heat; the later one is always calm and smaller
			var k := late(since_split(fx, s))
			var beat := 0.16 * sqrt(k) * (1.0 if ci == 0 else 0.8)
			var soft: bool = ci > 0 or fx.reduce_flashing or not fx.flash_at(anchor, fx.now, s.hull.L * 0.08 * sqrt(k), 28.0, 0.16)
			core.death_body(fx, s, anchor, Vector3.UP, fx.now, s.death_tier, soft, frame, beat, 0.28)
			_wisp(fx, s, anchor, fx.now + 0.12, 1.4, s.hull.L * 0.12 * (0.5 + 0.5 * k), Vector3.UP * s.hull.L * 0.05, 0.8 * (0.5 + 0.5 * k), frame)
			s.set_meta("death_cookoffs", (s.get_meta("death_cookoffs", []) as Array) + [[fx.now, beat, soft]])
			note(s, "cookoff"))


# Issue 3887: the two cables are authored thread strands (CABLE_KIND) pinned on the two nearest opposing real sites of the
# pieces' torn faces, not ribbons between offsets in the gap. Each cable is a strand from each face reaching half the gap,
# so the two meet in the middle and neither end is loose (rule 3); they are struck again every 0.15 s so they fray and tug
# while the pieces drift. The span is capped (rule 1): once the closest pair of sites is wider than gap_cap the cables
# snap early instead of stretching across a wide gap. The snap throws spark sprays out of both torn faces from the cable
# roots (they used to burst at the empty mid-gap point).
static func _cables(fx, s, wreck: Dictionary, ra: WeakRef, rb: WeakRef, col: Color, snap: bool) -> void:
	var a := ra.get_ref() as Node3D
	var b := rb.get_ref() as Node3D
	if not is_instance_valid(a) or not is_instance_valid(b):
		return
	if s.has_meta("death_tether_snapped"):
		return   # an early snap (the gap outgrew the cap) already let them go
	var L: float = s.hull.L
	var cap := gap_cap(s)
	var pairs: Array = []
	for slot in 2:
		var pr := face_pair(a, b, -1.0, slot)
		if not pr.is_empty() and (pairs.is_empty() or (pr[0] as Vector3).distance_to(pairs[0][0]) > L * 0.01): pairs.append(pr)
	var wide: bool = not pairs.is_empty() and float(pairs[0][2]) > cap
	if wide:
		snap = true
	# Neon on PR 1666: the cables hold the two pieces back (their parting speed damped to 35%), and the snap lets them go
	_hold(wreck, a, not snap)
	_hold(wreck, b, not snap)
	var step: int = s.get_meta("death_tether_step", 0)
	s.set_meta("death_tether_step", step + 1)
	if snap:
		s.set_meta("death_tether_snapped", true)
		for pr in pairs:
			for end in 2:
				var nd: Node3D = a if end == 0 else b
				var site: Vector3 = pr[end]
				sparks(fx, s, "tether_snap", site, face_normal(nd, site), fx.now, L * 0.1, 0.3, 1.8, _piece_vel(wreck, nd), null,
					{"anchored": true, "gap": float(pr[2]), "cap": cap})
		burn(fx, 2 * 8 * 2)   # the old snap streaks' directions
		note(s, "tether_snap")
		if wide: note(s, "tether_cap")
		return
	if step % 3 != 0:
		return
	for pr in pairs:
		var pa: Vector3 = pr[0]
		var pb: Vector3 = pr[1]
		var gap: float = pr[2]
		var reach := clampf(gap * 0.55, float(s.hull.W) * 0.05, cap * 0.5)   # two halves never span more than the cap
		for end in 2:
			var nd: Node3D = a if end == 0 else b
			var root: Vector3 = pa if end == 0 else pb
			var toward: Vector3 = ((pb - pa) if end == 0 else (pa - pb))
			toward = toward.normalized() if gap > 1e-3 else face_normal(nd, root)
			piece(fx, null, "tether_cable", CABLE_KIND, root, toward, fx.now, reach / REACH_SHARE, 0.17, col, 1.5,
				_piece_vel(wreck, nd), 1.0, {"anchored": true, "gap": gap, "cap": cap, "span": reach * 2.0})


# A wreck piece's drift (a physics piece's own velocity, a kinematic one's wreck "fires" entry), so a piece rooted on it rides along.
static func _piece_vel(wreck: Dictionary, nd: Node3D) -> Vector3:
	var rb := nd as RigidBody3D
	if rb != null: return rb.linear_velocity
	for f in wreck.get("fires", []):
		if f.get("node") == nd and f.has("vel"): return f["vel"]
	return Vector3.ZERO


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
	var vi: Color = s.fac.damage_glow
	var at := T + 0.25
	# issue 3887: the inward snap is the authored gather (muzzle.py lw_muzzle_gather_lance: tilted hoops closing on the
	# focus, motes spiralling in on curved paths, the focus swelling), sized so its motes start where Pick A's ten code
	# dots did (a quarter of the length out) and close on the core over the same 0.28 s. It sits on the hull's own core
	# plane, so it reads as the violet core collapsing into the wreck; two staggered turns keep Pick A's dense swirl.
	var frame: Transform3D = s.xf()
	var up: Vector3 = frame.basis.y.normalized()
	for j in 2:
		piece(fx, null, "implode", GATHER_KIND, center, up, at + 0.03 * j, L * 0.25 / GATHER_SHARE * (1.0 - 0.18 * j), 0.28,
			vi, 1.4 - 0.3 * j, Vector3.ZERO, 0.0, {"anchored": true})
	burn(fx, 10 * 3)   # the old dots' directions and sprite seeds
	var contact: Dictionary = s.hull.contact_surface(frame.affine_inverse() * center, Vector3.UP, true)
	if not contact.is_empty():
		load("res://fx/layers/core.gd").death_body(fx, s, frame * contact.p, frame.basis * contact.n,
			at + 0.25, s.death_tier, true, frame, 0.14, 0.30)


# Chorus: two or three slow chitin twitches after the break (a piece jerks a little about a random axis), with a wet puff.
static func _twitch(fx, s, nodes: Array, T: float) -> void:
	note(s, "twitch")
	var n := 2 + posmod(hash(str(s.id)), 2)
	for j in n:
		if nodes.is_empty():
			break
		var ref := weakref(nodes[j % nodes.size()])
		var axis: Vector3 = fx.rdir()
		fx.later(T + 1.2 + j * 1.3 + fx.rng.randf() * 0.4, func l_twitch() -> void:
			var nd := ref.get_ref() as Node3D
			if not is_instance_valid(nd): return
			# issue 3887 (rule 2): each later twitch is weaker, its jerk and its wet jet stepping down as the body dies
			var kk := 0.5 + 0.5 * late(since_split(fx, s))
			# eased over about 0.25 s (Neon on PR 1666): a slow organic spasm, never a one-frame snap
			for k in 8:
				var w := smoothstep(0.0, 1.0, float(k + 1) / 8.0) - smoothstep(0.0, 1.0, float(k) / 8.0)
				fx.later(fx.now + k * 0.032, func l_twitch_step() -> void:
					var nd2 := ref.get_ref() as Node3D
					if is_instance_valid(nd2):
						nd2.rotate(axis, 0.07 * w * kk)
						note(s, "twitch_step"))
			if s.has_meta("death_rupture"):
				var face: Array = nd.get_meta("rupture_face", [])
				var debris = _death().LAYERS.mod("debris")
				if debris != null and face.size() == 2:
					debris.organic_jet(fx, s.get_meta("death_rupture"), nd.to_global(face[0]),
						(nd.global_basis * (face[1] as Vector3)).normalized(), fx.now, s.hull.L * 0.065 * kk, 0.24, "twitch", nd)
			else:
				# issue 3887: the wet puff is the authored Chorus ichor vent rooted on the piece's own torn face and riding
				# it (was a pooled mist sprite at the piece's centre)
				var sites := face_sites(nd)
				var p: Vector3 = sites[0] if not sites.is_empty() else nd.global_position
				DEATH_VFX.emit_chorus_ichor(fx, null, p, face_normal(nd, p), fx.now, s.hull.L * 0.1 * kk, 0.84 * kk,
					Vector3.ZERO, nd, piece_frame(nd), j)
				burn(fx, 1))


# The cooling battlefield (issue 1587 section 4): 2 or 3 quiet pops on the wreck between AFTER_FROM and AFTER_TO seconds
# after the break: a tiny ember burst or a faint short vent wisp. Issue 3887: the embers are an authored ember spray on a
# real torn-face site (were analytic streaks), and every pop steps down with the wreck's heat (rule 2): by now late() has
# it near its floor, under every split-time beat.
static func _afterlife(fx, s, nodes: Array, T: float) -> void:
	var n := 2 + posmod(hash(str(s.id)) >> 3, 2)
	var ember: bool = s.faction not in ["ithar", "chorus"]
	for j in n:
		if nodes.is_empty():
			break
		var ref := weakref(nodes[(j * 3) % nodes.size()])
		var at := T + lerpf(AFTER_FROM, AFTER_TO, (float(j) + fx.rng.randf() * 0.8) / float(n))
		fx.later(at, func l_after() -> void:
			var nd := ref.get_ref() as Node3D
			if not is_instance_valid(nd): return
			var sites := face_sites(nd)
			var p: Vector3 = sites[j % sites.size()] if not sites.is_empty() else nd.to_global(nd.get_meta("tear_site", Vector3.ZERO))
			var L: float = s.hull.L
			var k := late(since_split(fx, s))
			if ember and j % 2 == 0:
				piece(fx, null, "after_ember", EMBER_KIND, p, face_normal(nd, p), fx.now, L * 0.1 * (0.5 + 0.5 * k), 0.4,
					fx.spark_colour(s.faction, fx.SparkRole.DEATH), 1.5 * k, Vector3.ZERO, 1.0,
					{"cool": k, "dt": since_split(fx, s), "anchored": true})
				burn(fx, 3 * 2)
			else:
				_wisp(fx, s, p, fx.now, 0.9, L * 0.025 * (0.5 + 0.5 * k), Vector3.UP * L * 0.04, 0.22 * (0.5 + 0.5 * k), piece_frame(nd))
			note(s, "after"))
	note(s, "after_%d" % n)


# A small hull's compact faction pop (ARCH_POP).
static func _mini_pop(fx, s, p: Vector3, T: float) -> void:
	var L: float = s.hull.L
	note(s, "mini_" + str(s.faction))
	match s.faction:
		"hegemony":
			# issue 3887: two authored arc trees crackle out of the pop (were two code zig-zag ribbons)
			for j in 2:
				piece(fx, s, "mini_arc", str(ARC_KIND["hegemony"]), p, fx.rdir(), T + j * 0.06, L * 0.4 / TREE_SHARE, 0.18,
					LOOK.core(s.faction), 1.4, Vector3.ZERO, 1.0)
				burn(fx, 1)
		"ithar":
			burn(fx, 10 * 2)   # glass throws no death sparks (fx.spark's own rule): the old streaks drew nothing but rolled
		"chorus":
			# issue 3887: the authored Chorus rupture burst (was a pooled mist sprite)
			DEATH_VFX.emit_chorus_rupture(fx, s, p, Vector3.UP, T, L * 0.3, 0.9)
			burn(fx, 1)
		"voidsworn":
			# issue 3887: one rising authored ember spray (was a single analytic streak)
			piece(fx, s, "mini_ember", EMBER_KIND, p, Vector3.UP, T, L * 0.2, 0.4,
				fx.spark_colour(s.faction, fx.SparkRole.DEATH), 1.3, Vector3.ZERO, 1.0)
		"corsair":
			spawn_shreds(fx, s, p, Vector3.ZERO, 1)
		"deathless":
			_implode(fx, s, p, T - 0.25)
