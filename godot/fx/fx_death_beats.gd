extends RefCounted
# Issue 1586 (Neon's Nov 21-22 death and hull FX audit): more death variety without per-ship bakes. A death is now
# faction tell x kill cause x hull tier archetype x what stays after. fx_death.gd keeps the break itself; this file adds the
# one-shot beats on top. Since issue 3887 every drawn piece is an authored flipbook (piece(), below) or the shared authored
# debris and gas; code only places, moves, sizes and times them (RULEBOOK 6.9a). View only: the rules never see any of it.
#
#   kill cause (on the death frame, fx_death._death_inner and _hulk):
#     flay   gauss or doom: gas jets punch out along the shot line, spall at the entry and the exit, extra shreds at the break
#     ram    the ram's crush: metal sparks at the struck point, the pieces spin hard off centre (fx_death reads death_spin)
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
# The Hullbreaker tether's braided strand (issue 3887). The editable SVG master sits beside its double-resolution texture.
# Loaded at runtime (not compile-time preload) so cold-checkout shader bank builds need no .godot/imported/ cache (issue 4234).
const LOOM_PATH := "res://assets/fx/parting_loom.png"
static var _loom_tex: Texture2D = null


static func loom_texture() -> Texture2D:
	if _loom_tex == null:
		_loom_tex = ResourceLoader.load(LOOM_PATH, "Texture2D") as Texture2D
	return _loom_tex


static func clear_static() -> void:
	_loom_tex = null

# ---------------------------------------------------------------- authored pieces (issue 3887, RULEBOOK 6.9a, R492)
# Every thrown spark, mote, cable, glow and late arc that a death draws (this file and fx_death.gd) is an authored Blender
# flipbook from the weapon layer bakes (tools/blender/vfx/weapon_layers: impact.py, muzzle.py, shield.py, wave2.py; packed
# under fx/atlases/weapons), tinted with the faction's own death colour from faction_looks.json, or the Chorus ichor and
# Meridian busbar bakes. No pooled sprite, ribbon or analytic spark streak is drawn here: code only places, points, sizes and
# times the pieces. piece() logs each one in fx.dstate["death_pieces"] for fx/test/death_authored_3887_check.gd.
const THREAD_KIND := {"sunward": "lw_impact_threads_macro", "hullbreakers": "lw_impact_threads_rockets",
	"meridian": "lw_impact_threads_gauss", "glasswrights": "lw_impact_glints", "eclipse": "lw_impact_embers", "chorus": ""}
# A late arc that stays on one torn face: a branching tree crawling over the bulkhead from a real site (shield.py's trees,
# the Glasswright star tree; the Chorus gets curled lance threads, a wet nerve twitch rather than lightning).
const ARC_KIND := {"sunward": "lw_shield_arc_shell", "hullbreakers": "lw_shield_arc_torp", "meridian": "lw_shield_arc_gauss",
	"glasswrights": "lw_shield_arc_star", "eclipse": "lw_shield_arc_gauss", "chorus": "lw_impact_threads_lance"}
const EMBER_KIND := "lw_impact_embers"           # soft cooling points drifting out on curved paths
const POP_KIND := "lw_muzzle_pop"                # a tight white-hot pop: a blink, a flash fleck
const GLOW_KIND := "lw_muzzle_heat"              # a soft heat glow disc that cools and shrinks: a held light
const MOTE_KIND := GLOW_KIND                     # an Eclipse implosion mote: a shrinking glow converging on the core
const MOTES := 10                                # Pick A's ten converging motes
const MOTE_LIFE := 0.28                          # ...from the split to the hard core flash (DeathTimeline.core_delay)
const LOOM_KIND := "parting_loom"                # the tether strand's row in the death_pieces log (assets/fx/parting_loom)
const REACH_SHARE := 0.62    # the longest baked thread's reach past its root, as a share of the card (2.6 - 0.55 of 4)
const TREE_SHARE := 0.34     # a shield tree's longest arm from its root (reach 1.35 of the 4 unit tile)
# Ryan, Dec 9 2026 18:52 UTC, the three late-aftermath rules:
#   1 gap cap: a cross-gap arc spans at most GAP_CAP_SHARE of the hull's beam (meridian.gd TICK_GAP_MAX_SHARE) and the
#     Hullbreaker tether at most CABLE_CAP_SHARE; past it the effect moves onto the torn faces (same-face trees,
#     face-anchored sparks) or the tether snaps that frame, never stretched over a wide gap.
#   2 monotonic decay: late() steps every post-split tick, spark, vent and flare down in brightness, count and size
#     with time since the split, so nothing 3.5 to 4 s later fires at split brightness.
#   3 anchored: every late piece starts on a real site (a torn face's edge sites, tear_site, a hull ray), never mid-gap,
#     and rides its piece: cards that span two pieces are pinned to a socket on each, one-piece cards follow their piece
#     (meridian.gd pin / follow, re-seated every frame by update_links).
const GAP_CAP_SHARE := 0.82
const CABLE_CAP_SHARE := 0.55   # the tether is a short taut strand: it snaps once its sockets part wider than this
const CABLE_HOLD := 0.4         # the planned snap, after the tether first goes taut (Pick A's 9 strikes, 0.05 s apart)
const SNAP_PUNCH := 0.004       # issue 4558: the snap's second jolt, under a small hull's break (0.006 and 0.18)
const SNAP_SHAKE := 0.15
# Issue 3887 (Neon on PR 3970: the braid never read on C19_51). The tether goes taut when the bite clears: CABLE_HOLD runs
# from the break plus the timeline's core_delay (0.28 s on cruisers and capitals, whose bite fragments plug the cut until
# then), so the whole 0.4 s pull shows across the opening gap. The cap snap (CABLE_CAP_SHARE) still wins whenever it comes.
const LOOM_WIDTH_SHARE := 0.09  # the braid card's width, of the beam (the painted strands fill about 60% of it)...
const LOOM_MIN_PX := 10.0       # ...never under this many pixels at 1080p, so it reads at the battle camera (170)
const LOOM_LIFT_SHARE := 0.06   # each end lifted this share of the beam toward the camera, out of the torn lip it sits on
const LOOM_GLOW := 2.4          # the braid's own heat: its painted strands times a whitened rim colour, drawn over the gap
const LOOM_SPACING_SHARE := 0.08  # a second cable's sockets sit at least this share of the beam from the first's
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


# Rule 1 for the Hullbreaker tether: the widest its sockets may part before it snaps.
static func cable_cap(s) -> float:
	return CABLE_CAP_SHARE * float(s.hull.W)


# Rule 2 for counts: how many of `maximum` releases a late beat `dt` s after the split still lets out (at least one).
static func release_count(maximum: int, dt: float) -> int:
	return maxi(ceili(float(maximum) * late(dt)), 1)


# Spend `n` draws of the shared effects stream: a replaced code shape made these, and the rest of the death keeps its rolls.
static func burn(fx, n: int) -> void:
	for i in n:
		fx.rng.randf()


# One authored piece (see the block at the top). `p` is the anchor: for a spray (directional 1) the baked root is put on
# it (fx_weapons.card_shift), for a centred piece the card's centre. `size` is in world units. `src` is the ship for a
# piece on its plating and null for one between drifting pieces (it books no spawn against the old hull). `parent`, a wreck piece, makes
# the card ride that piece (its root and axis kept in the piece's frame every frame) instead of flying on `vel`. The draw
# runs on a private seed and puts the shared stream back, so pieces never move the death's other rolls. Returns true
# when a piece was queued.
static func piece(fx, src, role: String, kind: String, p: Vector3, axis: Vector3, at: float, size: float, life: float,
		col: Color, power := 1.0, vel := Vector3.ZERO, directional := 1.0, extra := {}, parent: Node3D = null) -> bool:
	if kind == "" or not p.is_finite() or not axis.is_finite() or size <= 1e-4 or life <= 0.0 or col.a <= 0.0:
		return false
	var ax := axis.normalized() if axis.length_squared() > 1e-8 else Vector3.UP
	var u: float = maxf(float(fx.unit), 1e-4)
	var strength := power * (0.65 if fx.reduce_flashing else 1.0)
	# Setting seed resets the state and stays set, so both go back after (death_picture_seed hashes fx.rng.seed).
	var keep_seed: int = fx.rng.seed
	var keep: int = fx.rng.state
	fx.rng.seed = hash(Vector4(p.x, p.y, p.z, at)) ^ hash(role)
	var ok := false
	var riding := is_instance_valid(parent) and parent.is_inside_tree()
	if riding:
		ok = _ride(fx, parent, kind, p, ax, at, size / u, life, col, strength, directional, src)
	elif kind.begins_with("lw_shield_arc"):
		ok = load("res://fx/layers/shield.gd").draw_emissive(fx, kind, p, ax, at, size / u, life, col, strength, vel,
			1.0, directional, 2.0, src)
	else:
		ok = BOOK.draw(fx, kind, p, ax, at, size / u, life, col, strength, vel, 1.0, directional, 2.0, src)
	fx.rng.seed = keep_seed
	fx.rng.state = keep
	if fx.dstate.has("death_pieces"):
		var row := {"role": role, "kind": kind, "at": at, "p": p, "axis": ax, "size": size, "life": life, "power": strength,
			"col": col, "ok": ok, "riding": riding, "ship": str(src.id) if src is Object and is_instance_valid(src) else ""}
		row.merge(extra)
		log_piece(fx, row)
	return ok


# A piece riding one wreck piece: the same pooled card and shader parameters as the free flipbook (fx_weapons._weapon_gas,
# shield.draw_emissive), but seated on the piece and followed every frame (meridian.gd follow), so a late spray, ember
# vent or arc tree stays on its torn face as the half drifts and rolls. Every parameter is set on every take.
static func _ride(fx, nd: Node3D, kind: String, p: Vector3, ax: Vector3, at: float, size_u: float, life: float,
		col: Color, strength: float, directional: float, src) -> bool:
	var arc := kind.begins_with("lw_shield_arc")
	if not BOOK.has(kind):
		return BOOK.draw(fx, kind, p, ax, at, size_u, life, col, strength, Vector3.ZERO, 1.0, directional, 2.0, src)
	var seed: float = fx.rng.randf()
	var FXW = load("res://fx/fx_weapons.gd")
	var lp: Vector3 = nd.to_local(p)
	var la: Vector3 = nd.global_basis.inverse() * ax
	var ref := weakref(nd)
	fx.later(at, func l_ride() -> void:
		var host := ref.get_ref() as Node3D
		if not is_instance_valid(host) or not host.is_inside_tree() or host.is_queued_for_deletion(): return
		var mi: MeshInstance3D
		if arc:
			var SHIELD = load("res://fx/layers/shield.gd")
			mi = fx.picture("wgas_add|" + kind, func() -> ShaderMaterial: return SHIELD._emissive_material(fx, kind),
				"fx_weapon_" + kind)
		else:
			mi = fx.picture("wgas|" + kind, func() -> ShaderMaterial: return FXW._weapon_gas_material(fx, kind),
				"fx_weapon_" + kind)
		var axis_now: Vector3 = (host.global_basis * la).normalized()
		var m := mi.material_override as ShaderMaterial
		mi.extra_cull_margin = size_u * 3.0
		m.set_shader_parameter("born", at)
		m.set_shader_parameter("lifetime", life)
		m.set_shader_parameter("extent", size_u * fx.unit * (0.25 if m.has_meta("route") else 1.0))
		m.set_shader_parameter("intensity", strength)
		m.set_shader_parameter("plasma", 1.0)
		m.set_shader_parameter("hot", 1.0)
		m.set_shader_parameter("directional", directional)
		m.set_shader_parameter("root_shift", FXW.card_shift(kind))
		m.set_shader_parameter("tear_normal", axis_now)
		m.set_shader_parameter("velocity", Vector3.ZERO)
		m.set_shader_parameter("min_pixels", 2.0)
		m.set_shader_parameter("weapon_tint", Vector3(col.r, col.g, col.b))
		m.set_shader_parameter("opacity", 1.0)
		m.set_shader_parameter("spin", seed * TAU)
		m.set_shader_parameter("soft_flash", 0.0)
		m.set_shader_parameter("calm_intensity", 0.0)
		m.set_shader_parameter("fade_soft_opacity", false)
		if arc:
			m.set_shader_parameter("surface_mode", 0.0)
			m.set_shader_parameter("dome_curve", Vector2.ZERO)
			m.set_shader_parameter("max_extent", 0.0)
		mi.global_position = host.to_global(lp)
		mi.set_meta("death_ride", host.get_instance_id())
		MERIDIAN.follow(fx, mi, host, mi.global_position, axis_now)
		fx.later(at + life + 0.1, fx.free_picture.bind(weakref(mi), int(mi.get_meta("pic_gen")))))
	if src != null: fx.record_spawn(src, p, true)
	return true


# The log a check reads (fx.dstate["death_pieces"], capped at LOG_CAP). Only a check opts in, by setting the key before
# the death: live play never builds a row.
static func log_piece(fx, row: Dictionary) -> void:
	if not fx.dstate.has("death_pieces"): return
	var log: Array = fx.dstate["death_pieces"]
	log.append(row)
	if log.size() > LOG_CAP: log.pop_front()


# The Hullbreaker tether's strand: the hand-painted braid (assets/fx/parting_loom) stretched from socket `a` to socket `b`
# on one pooled card. Only its X axis runs along the real 3D socket separation, depth included; its width faces the camera.
# update_links re-seats `span` and the centre every frame while both pieces drift.
# Issue 3887 (Neon on PR 3970): the braid was additive in the deep Hullbreaker rim red over the core fireball, a few pixels
# wide and buried in the lip it sits on, so it never showed. Now it is drawn over what is behind it in its painted strands
# warmed by a whitened rim colour (a hot cable over dark space, a dark-cored strand against the fire); each end is lifted
# `lift` toward the camera along its own view ray (its socket stays on the same pixel); and its width keeps `min_px`
# pixels at 1080p (tint.a is the braid's glow).
const LOOM_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, blend_mix;
global uniform float scene_t;
global uniform float fx_gain;
uniform sampler2D artwork : source_color, filter_linear, repeat_disable;
uniform vec4 tint : source_color;
uniform vec3 span;
uniform vec2 sizes;
uniform float born;
uniform float lifetime;
uniform float lift = 0.0;
uniform float min_px = 0.0;
varying float fade;
void vertex() {
	float age = clamp((scene_t - born) / max(lifetime, 0.0001), 0.0, 1.0);
	vec3 p = (VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0)).xyz;
	vec3 axis = (VIEW_MATRIX * vec4(span, 0.0)).xyz;
	vec2 right = length(axis.xy) > 0.0001 ? normalize(axis.xy) : vec2(1.0, 0.0);
	p += VERTEX.x * axis;
	p -= normalize(p) * min(lift, 0.5 * length(p));
	float per_px = 2.0 * max(-p.z, 0.01) / (max(abs(PROJECTION_MATRIX[1][1]), 0.0001) * 1080.0);
	float width = max(mix(sizes.x, sizes.y, age), min_px * per_px);
	p.xy += VERTEX.y * vec2(-right.y, right.x) * width;
	POSITION = PROJECTION_MATRIX * vec4(p, 1.0);
	fade = step(born, scene_t) * (1.0 - smoothstep(0.91, 1.0, age));
}
void fragment() {
	vec4 art = texture(artwork, UV);
	ALBEDO = art.rgb * mix(tint.rgb, vec3(1.0), 0.45) * tint.a * fx_gain;
	ALPHA = art.a * fade;
}
"""


static func loom_material(fx) -> ShaderMaterial:
	var mat: ShaderMaterial = fx.mat(LOOM_SHADER, 2)
	mat.set_shader_parameter("artwork", loom_texture())
	mat.set_shader_parameter("lifetime", 0.01)
	return mat


static func loom(fx, a: Vector3, b: Vector3, at: float, life: float, col: Color, power: float, width: float, lift := 0.0,
		min_px := 0.0) -> MeshInstance3D:
	var pic: MeshInstance3D = fx.picture("death_loom", loom_material.bind(fx), "DeathLoom")
	fx.later(at + life, fx.free_picture.bind(weakref(pic), int(pic.get_meta("pic_gen"))))
	var span := b - a
	pic.global_position = (a + b) * 0.5
	pic.extra_cull_margin = width * 2.0 + span.length() + lift
	pic.set_meta("fx_picture_kind", "loom")
	var mat := pic.material_override as ShaderMaterial
	mat.set_shader_parameter("artwork", loom_texture())
	mat.set_shader_parameter("span", span)
	mat.set_shader_parameter("sizes", Vector2(width, width * 0.72))
	mat.set_shader_parameter("born", at)
	mat.set_shader_parameter("lifetime", life)
	mat.set_shader_parameter("lift", lift)
	mat.set_shader_parameter("min_px", min_px)
	mat.set_shader_parameter("tint", Color(col, minf(power, 0.65) if fx.reduce_flashing else power))
	return pic


# A faction's spark spray as one authored thread piece, rooted on `p` and thrown along `axis`, reaching about `reach`
# world units. The Chorus throws no sparks (it tears: wet flecks come from debris()); glass throws no death sparks.
static func sparks(fx, s, role: String, p: Vector3, axis: Vector3, at: float, reach: float, life: float, power := 1.6,
		vel := Vector3.ZERO, src = null, extra := {}, parent: Node3D = null) -> bool:
	var tint: Color = fx.spark_colour(s.faction, fx.SparkRole.DEATH)
	if tint.a <= 0.0 or s.faction == "glasswrights": return false   # glass throws no death sparks (fx.spark's own rule)
	return piece(fx, src, role, str(THREAD_KIND.get(s.faction, "lw_impact_threads_macro")), p, axis, at,
		maxf(reach, 1e-3) / REACH_SHARE, life, tint, power, vel, 1.0, extra, parent)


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


# Issue 3887: the real sites (world) of `nd`'s torn face toward `other`. A labelled piece keeps one face per open joint
# (fx_death "face_sites_to", keyed by the neighbour's plan index), so a middle piece's far cut never pairs a cable; any other
# piece has only the one cut, its face_sites.
static func gap_sites(nd: Node3D, other: Node3D) -> PackedVector3Array:
	var to: Dictionary = nd.get_meta("face_sites_to", {})
	var raw: Variant = to.get(int(other.get_meta("piece_i", -1)), null) if is_instance_valid(other) else null
	if not raw is PackedVector3Array: return face_sites(nd)
	var out := PackedVector3Array()
	for q in (raw as PackedVector3Array):
		if q.is_finite(): out.append(nd.to_global(q))
	return out if not out.is_empty() else face_sites(nd)


# Issue 3887: the tether's socket pairs, nearest first, each site used once, none wider than `cap`. Unlike Meridian's
# _closest_opposing_pairs it keeps a pair on one shared lip vertex (zero apart when the cut has only just opened), the
# truest socket pair across the cut plane: that cable starts at no length and grows straight across as the gap widens.
static func socket_pairs(sa: PackedVector3Array, sb: PackedVector3Array, cap: float) -> Array:
	var cands: Array = []
	for ia in sa.size():
		for ib in sb.size():
			var d := sa[ia].distance_to(sb[ib])
			if d <= cap: cands.append({"ia": ia, "ib": ib, "a": sa[ia], "b": sb[ib], "dist": d})
	cands.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		if not is_equal_approx(float(x["dist"]), float(y["dist"])): return float(x["dist"]) < float(y["dist"])
		if int(x["ia"]) != int(y["ia"]): return int(x["ia"]) < int(y["ia"])
		return int(x["ib"]) < int(y["ib"]))
	var used_a := {}
	var used_b := {}
	var out: Array = []
	for c in cands:
		if used_a.has(c["ia"]) or used_b.has(c["ib"]): continue
		used_a[c["ia"]] = true
		used_b[c["ib"]] = true
		out.append(c)
	return out


# Issue 3887: the sites the camera can see, of a cut's rim (world): those on the camera's side of the rim's own centre, so
# a cable is not seated on the far lip behind the hull. All of them when fewer than two face it or there is no camera.
static func seen_sites(fx, sites: PackedVector3Array) -> PackedVector3Array:
	if sites.size() < 3 or not is_instance_valid(fx.camera): return sites
	var mid := Vector3.ZERO
	for q in sites: mid += q
	mid /= float(sites.size())
	var eye: Vector3 = fx.camera.global_position
	var out := PackedVector3Array()
	for q in sites:
		if (q - mid).dot(eye - q) >= 0.0: out.append(q)
	return out if out.size() >= 2 else sites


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
# arc pinned end to end (meridian.gd arc and fork) to both drifting sockets, retired the frame they part past the cap;
# other factions get their own tinted branching tree from each face, its arms running along the gap to meet the other's
# mid-way, each tree riding its own piece. Draws nothing from the shared stream (the caller spends the old ribbon's and
# contact pop's two draws). Returns [a, b, mode].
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
	if mode == "cross_gap" and s.faction == "meridian" and MERIDIAN.ready():
		var pic := MERIDIAN.arc(fx, s, a, b)
		if pic != null: MERIDIAN.pin(fx, pic, na, a, nb, b, cap)
		var row := {"role": "arc_jump", "kind": "meridian_arc", "at": fx.now, "p": (a + b) * 0.5, "axis": (b - a).normalized(),
			"size": d / MERIDIAN.ARC_REACH, "life": MERIDIAN.life("arc"), "power": 1.65, "ship": str(s.id), "ok": pic != null,
			"riding": pic != null}
		row.merge(extra)
		log_piece(fx, row)
	elif mode == "cross_gap":
		var gd := (b - a) / maxf(d, 1e-4)
		var tangent := gd.cross(Vector3.UP)
		tangent = tangent.normalized() if tangent.length_squared() > 1e-6 else gd.cross(Vector3.RIGHT).normalized()
		var size := clampf(d * 0.5, W * 0.04, cap * 0.5) / TREE_SHARE
		for end in 2:
			piece(fx, null, "arc_jump", kind, a if end == 0 else b, tangent, fx.now + 0.01 * end, size, 0.2, col, 2.2,
				Vector3.ZERO, 1.0, extra, na if end == 0 else nb)
	else:
		piece(fx, null, "arc_jump", kind, a, face_normal(na, a), fx.now, W * 0.28 / TREE_SHARE, 0.2, col, 1.8,
			Vector3.ZERO, 1.0, extra, na)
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


# Issue 4441 (Playtest 9 note 003): with the strained death on, a small hull of any faction parts the calm, weighty way, so the
# two archetypes that fly it off (the torch and the roll) play as a snap or a pop. The id picks which, so ships numbered in a
# row take turns: their seeded rolls sit close together and would all fall in one band. A forced one still plays as asked.
static func calm_arch(fx, s) -> int:
	var a := pick_arch(fx, s)
	if a in [ARCH_SNAP, ARCH_POP] or s.has_meta("death_arch_force") or not _death().calm_split(fx, s, false): return a
	return ARCH_SNAP if hash(str(s.id)) % 2 == 0 else ARCH_POP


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
		var a := calm_arch(fx, s)
		s.set_meta("death_arch", a)
		note(s, "arch_" + ARCH_NAMES[a])
		if a == ARCH_TORCH:
			# the drive flares for 0.6 s (fx_ship.update keeps the flare while death_flare_until runs)
			s._eng_cur = 1.7
			s.set_meta("death_flare_until", T + 0.6)
		elif a == ARCH_ROLL:
			for j in 5:
				fx.later(T + 0.08 + j * 0.11, _roll_vent.bind(fx, s))
	if s.death_big and s.faction == "glasswrights":
		note(s, "web")   # fx_death shades the cracks directly on the glass's baked pane seams
	if s.death_big and s.faction == "meridian":
		_blackout(s, T + maxf(cut_at - 0.05, 0.0))   # all dark a few frames before the pieces part


# A Chorus rupture keeps its own approved look; a ram or the star's pull adds its cue on top (Codex review of PR 1666).
static func cause_cues(fx, s, cause: String, T: float, cut_at: float) -> void:
	if _death().melting(s):
		return
	match cause:
		"ram": _ram(fx, s, T)
		"tidal": _tidal(fx, s, T, cut_at)


# Called by fx_death._hulk once the cold hulk exists (cause dark or hulk).
static func on_hulk(fx, s, node: Node3D, cause: String) -> void:
	var ref := weakref(node)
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
	# Issue 4183: every hull vents from its own plating. The side of its box hung half a unit off a destroyer.
	var hit: Dictionary = s.hull.contact_surface(s.hull.c, Vector3.BACK, true)
	if not _death()._pilot_surface_death(s):
		if not hit.is_empty():
			p = xf * (hit.p as Vector3)
			n = (xf.basis * Vector3(hit.n)).normalized()
	else:
		if hit.is_empty(): return
		xf = _death()._death_pose(s, pose)
		p = xf * hit.p
		n = (xf.basis * Vector3(hit.n)).normalized()
		fx.record_surface_origin(s, "death vent", p, xf)
	_wisp(fx, s, p, fx.now, 0.45, s.hull.L * 0.12, n * s.hull.L * 0.9, 0.6)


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
				if _death().piece_open(fx, nd):
					piece(fx, null, "corridor_blink", POP_KIND, nd.global_transform * lp, nd.global_basis * ln, fx.now,
						h.L * 0.016, on, col, 0.9 * fade, Vector3.ZERO, 0.0)
					burn(fx, 1))
			t += on + 0.04 + fx.rng.randf() * 0.18
	note(s, "corridors")


static func _beacon(fx, s, ref: WeakRef) -> void:
	var node := ref.get_ref() as Node3D
	if not _death().piece_open(fx, node):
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
# Issue 4135: every beat below that rides a wreck piece asks piece_open first, so none starts on a piece that is gone, or
# on a frigate, destroyer or riser wreck that is about to go dark and sink. Those wrecks stay on the board, dark and below
# the ships (issue 4441; fx_death.gd, "wrecks that block and wrecks that lie low").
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
			"sunward": _embers(fx, s, nodes, T)
			"hullbreakers": _tether(fx, s, wreck, nodes, T)
			"glasswrights":
				# Issue 2814: no shafts across empty space. Keep the old draws so the rest of the death stays seeded.
				# Each of the four shafts drew two direction values and, only with flash off, one ribbon seed.
				var shaft_draws := 8 if preload("res://fx/fx_layers.gd").on("flash") else 12
				for j in shaft_draws:
					fx.rng.randf()
			"eclipse": _implode(fx, s, center, T)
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
		if s.faction != "glasswrights":
			piece(fx, s, "roll_end_fleck", POP_KIND, p, Vector3.UP, fx.now, L * 0.2, 0.12, col.lerp(Color.WHITE, 0.5), 2.0,
				Vector3.ZERO, 0.0)
		fx.rng.randf()
	note(s, "roll_end")


# Extra cosmetic shreds from the shared shard pool (fx.shd): no physics body, no new node, the same at every quality
# (Codex review of PR 1666: physical debris could allocate bodies on the break frame and showed nothing on Low).
static func spawn_shreds(fx, s, p: Vector3, vel: Vector3, n: int) -> void:
	var L: float = s.hull.L
	var base: Vector3 = vel + _death().held_velocity(fx, s)   # issue 4256: a late cut's shreds leave at the held drift
	for j in n:
		debris(fx, s, p, fx.now, 2.4, base + fx.rdir() * L * fx.rng.randf_range(0.25, 0.6), L * fx.rng.randf_range(0.015, 0.03), 0.5, 3.0, 0.25, 0.5)
	note(s, "shreds_%d" % n)


# Sunward: the hot iron seams tick and spit embers for 4 to 6 s after the split.
# Issue 3887: each tick is one authored ember spray rooted on a real torn-face site and thrown out of the face, and the
# ticks come in time order with their size, power and life stepping down as the iron cools (Ryan's rule 2: they used to
# fire at split brightness up to 5.6 s late, in random order).
# Each tick lets out release_count(3) sprays from neighbouring face sites (three at full heat, one once cool), and every
# spray rides its piece, so it stays on the seam as the half rolls away.
static func _embers(fx, s, nodes: Array, T: float) -> void:
	note(s, "embers")
	if nodes.is_empty(): return   # the old loop broke before its first roll
	var n := 6
	var times: Array = []
	for j in n:
		times.append(0.6 + fx.rng.randf_range(0.0, 5.0))
	times.sort()
	for j in n:
		var ref := weakref(nodes[j % nodes.size()])
		var slot := j
		fx.later(T + float(times[j]), func l_ember() -> void:
			var nd := ref.get_ref() as Node3D
			if not _death().piece_open(fx, nd): return
			var sites := face_sites(nd)
			if sites.is_empty(): return
			var dt := since_split(fx, s)
			var count := release_count(3, dt)
			var L: float = s.hull.L
			for c in count:
				# Issue 3887 (R2): each staggered spray reads the heat at its own birth, so a later one is never hotter
				# than the curve allows at the moment it appears
				var k := late(dt + 0.03 * c)
				var p: Vector3 = sites[(slot + c) % sites.size()]
				piece(fx, null, "ember_tick", EMBER_KIND, p, face_normal(nd, p), fx.now + 0.03 * c, L * 0.15 * (0.5 + 0.5 * k),
					0.5 * (0.6 + 0.4 * k), fx.spark_colour(s.faction, fx.SparkRole.DEATH), 1.5 * k, Vector3.ZERO, 1.0,
					{"cool": k, "dt": dt, "anchored": true, "count": count}, nd)
			burn(fx, 3 * 2))


# Navy: every window and light stays on through the tell, then all die on one frame as the hull breaks, like a tripped breaker
# (fx_death._update_dying reads death_blackout_at), a few frames before the pieces part.
static func _blackout(s, at: float) -> void:
	note(s, "blackout")
	s.set_meta("death_blackout_at", at)


# Hullbreakers: the two pieces either side of the crack that opened tug on two braided cables for 0.4 s once the bite clears
# (or until they part past the cap), the cables snap
# with a jolt of sparks, scrap canisters scatter, and two uneven cook-offs go off later.
static func _tether(fx, s, wreck: Dictionary, nodes: Array, T: float) -> void:
	note(s, "tether")
	if nodes.size() >= 2:
		var pair: Array = [nodes[0], nodes[1]]
		var gap: Array = s.get_meta("death_gap", [])
		if gap.size() == 2:
			# issue 3887 (as the Navy arcs, issue 1236 round 4): across the crack that opened, not a glued joint
			var by_i := {}
			for nd in nodes:
				if is_instance_valid(nd): by_i[int((nd as Node3D).get_meta("piece_i", -1))] = nd
			if by_i.has(int(gap[0])) and by_i.has(int(gap[1])): pair = [by_i[int(gap[0])], by_i[int(gap[1])]]
		# issue 3887 (Neon on PR 3970): taut once the bite clears, so the planned snap waits CABLE_HOLD past core_delay
		var tl = s.get_meta("death_timeline", null)
		var taut: float = maxf(float(tl.core_delay), 0.0) if tl != null else 0.0
		var tether := {"ra": weakref(pair[0]), "rb": weakref(pair[1]), "sockets": [], "pics": [], "snapped": false,
			"end": T + taut + CABLE_HOLD, "taut": T + taut, "col": _col(s, "rim", LOOK.core(s.faction))}
		s.set_meta("death_tether", tether)
		# The nine strikes keep their old times and draws (the last spends the old snap's), so the shared stream is
		# unchanged; the planned snap itself spends none and comes at the tether's end.
		for j in 9:
			fx.later(T + j * 0.05, _cables.bind(fx, s, wreck, tether, false, j == 8))
		fx.later(float(tether["end"]), _planned_snap.bind(fx, s, wreck, tether))
	spawn_shreds(fx, s, s.to_world(s.hull.c), Vector3.ZERO, 3)
	var cook := [2.4 + fx.rng.randf() * 0.6, 4.0 + fx.rng.randf() * 1.2]
	for ci in cook.size():
		var t: float = cook[ci]
		fx.later(T + t, func l_cookoff() -> void:
			if nodes.is_empty(): return
			var nd = nodes[posmod(int(t * 10.0), nodes.size())]
			if not _death().piece_open(fx, nd): return
			var core = load("res://fx/layers/core.gd")
			var anchor: Vector3 = nd.to_global(nd.get_meta("tear_site", Vector3.ZERO))
			# The smoke guard measures this detached burst against the moving piece, not the old ship.
			var frame: Transform3D = nd.global_transform * Transform3D(Basis.IDENTITY, -Vector3(nd.get_meta("piece_cen", Vector3.ZERO)))
			# issue 3887 (rule 2): the cook-offs step down with the wreck's heat; the later one is always calm and smaller,
			# and each burst rides its piece (rule 3) with its glow cooled the same way
			var k := late(since_split(fx, s))
			var beat := 0.16 * sqrt(k) * (1.0 if ci == 0 else 0.8)
			var soft: bool = ci > 0 or fx.reduce_flashing or not fx.flash_at(anchor, fx.now, s.hull.L * 0.08 * sqrt(k), 28.0, 0.16)
			core.death_body(fx, s, anchor, Vector3.UP, fx.now, s.death_tier, soft, frame, beat, 0.28, s.faction, false,
				nd as Node3D, k)
			_wisp(fx, s, anchor, fx.now + 0.12, 1.4, s.hull.L * 0.12 * (0.5 + 0.5 * k), Vector3.UP * s.hull.L * 0.05, 0.8 * (0.5 + 0.5 * k), frame)
			s.set_meta("death_cookoffs", (s.get_meta("death_cookoffs", []) as Array) + [[fx.now, beat, soft]])
			note(s, "cookoff"))


# Issue 3887: the tether is the hand-painted braided loom (assets/fx/parting_loom, one continuous taut strand per cable),
# pinned on the two nearest opposing real sites of the pieces' torn faces and re-seated on both drifting sockets every
# frame (meridian.gd pin / update_links), never a code ribbon between offsets in the gap. Rule 1: no cable is seated across
# more than cable_cap (0.55 of the beam), and the instant any cable's sockets part wider than that the whole tether snaps
# on that frame, once and for good (update_links calls _snap; it never re-seats). Otherwise it snaps as planned
# CABLE_HOLD after it went taut (_planned_snap, once the bite cleared). The snap throws spark sprays out of both torn faces from the real sockets, riding their pieces (rule 3;
# they used to burst at the empty mid-gap point). Each strike spends the old ribbons' or snap streaks' draws, so the
# shared stream reads exactly as before whenever the tether snaps.
# `planned` snaps the tether now (a check's direct call); `last` marks the ninth strike, which spends the old snap's draws.
# Issue 3887: the sockets pair on each piece's face toward the other (gap_sites: a labelled middle piece's far cut is never
# used) and on the camera's side of the cut (seen_sites), and a second cable sits clear of the first so two strands read.
static func _cables(fx, s, wreck: Dictionary, tether: Dictionary, planned: bool, last := planned) -> void:
	var a := (tether["ra"] as WeakRef).get_ref() as Node3D
	var b := (tether["rb"] as WeakRef).get_ref() as Node3D
	if not is_instance_valid(a) or not is_instance_valid(b):
		_snap(fx, s, wreck, tether, "lost")
		return   # the old strike returned before its draws
	burn(fx, 2 * 8 * 2 if last else 2)   # the old snap's 16 streak directions, or the old strike's two ribbon seeds
	if tether["snapped"]: return
	if planned:
		_snap(fx, s, wreck, tether, "planned")
		return
	var cap := cable_cap(s)
	var sockets: Array = tether["sockets"]
	if not sockets.is_empty():
		# The looms are live (update_links); this strike only re-checks the cap so no order of updates lets one over-stretch.
		for sk in sockets:
			if a.to_global(sk[0]).distance_to(b.to_global(sk[1])) > cap:
				_snap(fx, s, wreck, tether, "cap")
				return
		_hold(wreck, a, true)
		_hold(wreck, b, true)
		return
	var sa := gap_sites(a, b)
	var sb := gap_sites(b, a)
	var pairs: Array = socket_pairs(seen_sites(fx, sa), seen_sites(fx, sb), cap)
	if pairs.is_empty(): pairs = socket_pairs(sa, sb, cap)   # the far lip, before none at all
	if pairs.is_empty():
		_snap(fx, s, wreck, tether, "cap")   # the joint opened too wide for a braid: never a strand across it
		return
	var W: float = s.hull.W
	var life: float = maxf(float(tether["end"]) - fx.now, 0.05)
	var width := W * LOOM_WIDTH_SHARE
	for pr in pairs:
		if sockets.size() == 2: break
		var pa: Vector3 = pr["a"]
		var pb: Vector3 = pr["b"]
		if not sockets.is_empty() and (pa.distance_to(a.to_global(sockets[0][0])) < W * LOOM_SPACING_SHARE
				or pb.distance_to(b.to_global(sockets[0][1])) < W * LOOM_SPACING_SHARE): continue
		var pic := loom(fx, pa, pb, fx.now, life, tether["col"], LOOM_GLOW, width, W * LOOM_LIFT_SHARE, LOOM_MIN_PX)
		MERIDIAN.pin(fx, pic, a, pa, b, pb, cap, true, _snap.bind(fx, s, wreck, tether, "cap"))
		sockets.append([a.to_local(pa), b.to_local(pb)])
		(tether["pics"] as Array).append([weakref(pic), int(pic.get_meta("pic_gen"))])
		log_piece(fx, {"role": "tether_cable", "kind": LOOM_KIND, "at": fx.now, "p": pa, "q": pb, "axis": (pb - pa).normalized(),
			"size": width, "life": life, "power": LOOM_GLOW, "col": tether["col"], "ok": true, "riding": true,
			"ship": "", "anchored": true, "gap": float(pr["dist"]), "cap": cap, "span": float(pr["dist"]),
			"end": float(tether["end"]), "lift": W * LOOM_LIFT_SHARE, "min_px": LOOM_MIN_PX})
	_hold(wreck, a, true)
	_hold(wreck, b, true)


# The tether lets go: once, for good. Every loom is retired, both pieces get their parting speed back, and each torn face
# spits sparks from its real cable sockets (from its nearest lip when the joint opened too fast for a braid). `why` is
# "planned" (CABLE_HOLD), "cap" (the sockets parted past cable_cap) or "lost" (a piece went away).
static func _snap(fx, s, wreck: Dictionary, tether: Dictionary, why: String) -> void:
	if tether["snapped"]: return
	tether["snapped"] = true
	tether["why"] = why
	tether["snap_at"] = fx.now
	var ra := (tether["ra"] as WeakRef).get_ref() as Node3D
	var rb := (tether["rb"] as WeakRef).get_ref() as Node3D
	var widest := 0.0   # the widest cable's socket gap on the snap frame (issue 3887 check)
	if is_instance_valid(ra) and is_instance_valid(rb):
		for sk in tether["sockets"]:
			widest = maxf(widest, ra.to_global(sk[0]).distance_to(rb.to_global(sk[1])))
	tether["snap_gap"] = widest
	for pk in tether["pics"]:
		fx.free_picture(pk[0], int(pk[1]))
	var a := (tether["ra"] as WeakRef).get_ref() as Node3D
	var b := (tether["rb"] as WeakRef).get_ref() as Node3D
	var ends: Array = [a, b]
	for nd in ends:
		if is_instance_valid(nd): _hold(wreck, nd, false)
	note(s, "tether_snap")
	if why == "cap": note(s, "tether_cap")
	if not is_instance_valid(a) or not is_instance_valid(b) or not a.is_inside_tree() or not b.is_inside_tree(): return
	var cap := cable_cap(s)
	var L: float = s.hull.L
	var W: float = s.hull.W
	var sockets: Array = tether["sockets"]
	# Issue 4558: the promised second jolt (deaths_and_hits.md, "Ashfall Hullbreakers"), only when a cable really held.
	if not sockets.is_empty():
		var mid := (a.global_position + b.global_position) * 0.5
		fx.punch(fx.now, SNAP_PUNCH, mid)
		if not fx.reduce_motion: fx.shake(fx.now, SNAP_SHAKE, mid)
	var spits: Array = []   # [node, world site, gap, reach]
	for sk in sockets:
		var pa: Vector3 = a.to_global(sk[0])
		var pb: Vector3 = b.to_global(sk[1])
		spits.append([a, pa, pa.distance_to(pb), L * 0.1])
		spits.append([b, pb, pa.distance_to(pb), L * 0.1])
	if spits.is_empty():
		var lip := face_pair(a, b, -1.0)
		if not lip.is_empty():
			spits.append([a, lip[0], float(lip[2]), W * 0.29])
			spits.append([b, lip[1], float(lip[2]), W * 0.29])
	for sp in spits:
		var nd: Node3D = sp[0]
		var site: Vector3 = sp[1]
		sparks(fx, s, "tether_snap", site, face_normal(nd, site), fx.now, sp[3], 0.3, 1.8, Vector3.ZERO, null,
			{"anchored": true, "gap": sp[2], "cap": cap, "why": why}, nd)


# Issue 3887: the planned snap, CABLE_HOLD after the tether went taut (the bite cleared). It spends no draws (the ninth
# strike already spent the old snap's), and does nothing once the cap or a lost piece has snapped it.
static func _planned_snap(fx, s, wreck: Dictionary, tether: Dictionary) -> void:
	if tether["snapped"]: return
	var a := (tether["ra"] as WeakRef).get_ref() as Node3D
	var b := (tether["rb"] as WeakRef).get_ref() as Node3D
	_snap(fx, s, wreck, tether, "planned" if is_instance_valid(a) and is_instance_valid(b) else "lost")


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
# Issue 4558: it starts on the split, T, so the motes close as the hard core flash goes off. It used to end 0.25 s after it.
static func _implode(fx, s, center: Vector3, T: float) -> void:
	note(s, "implode")
	var L: float = s.hull.L
	var vi: Color = s.fac.damage_glow
	# issue 3887: Pick A's ten motes, each now the baked heat-glow flipbook (muzzle.py lw_muzzle_heat: a soft disc that
	# cools and shrinks) tinted the Eclipse violet, starting a quarter of the length out on the flattened ring Pick A drew
	# and converging on the core over the same 0.28 s. The directions are rolled from the shared stream exactly as the
	# old dots rolled them, and each mote spends the old sprite's seed, so the rest of the death keeps its rolls.
	var frame: Transform3D = s.xf()
	for j in MOTES:
		var d: Vector3 = fx.rdir()
		d.y *= 0.4
		d = d.normalized()
		var p0: Vector3 = center + d * L * 0.25
		piece(fx, null, "implode", MOTE_KIND, p0, -d, T, L * 0.04, MOTE_LIFE, vi, 1.65, (center - p0) / MOTE_LIFE, 0.0,
			{"anchored": true, "focus": center, "p0": p0})
		fx.rng.randf()   # the old sprite's seed
	var contact: Dictionary = s.hull.contact_surface(frame.affine_inverse() * center, Vector3.UP, true)
	if not contact.is_empty():
		load("res://fx/layers/core.gd").death_body(fx, s, frame * contact.p, frame.basis * contact.n,
			T + 0.25, s.death_tier, true, frame, 0.14, 0.30)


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
			if not _death().piece_open(fx, nd): return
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
	var ember: bool = s.faction not in ["glasswrights", "chorus"]
	for j in n:
		if nodes.is_empty():
			break
		var ref := weakref(nodes[(j * 3) % nodes.size()])
		var at := T + lerpf(AFTER_FROM, AFTER_TO, (float(j) + fx.rng.randf() * 0.8) / float(n))
		fx.later(at, func l_after() -> void:
			var nd := ref.get_ref() as Node3D
			if not _death().piece_open(fx, nd): return
			var sites := face_sites(nd)
			var p: Vector3 = sites[j % sites.size()] if not sites.is_empty() else nd.to_global(nd.get_meta("tear_site", Vector3.ZERO))
			var L: float = s.hull.L
			var k := late(since_split(fx, s))
			if ember and j % 2 == 0:
				piece(fx, null, "after_ember", EMBER_KIND, p, face_normal(nd, p), fx.now, L * 0.1 * (0.5 + 0.5 * k), 0.4,
					fx.spark_colour(s.faction, fx.SparkRole.DEATH), 1.5 * k, Vector3.ZERO, 1.0,
					{"cool": k, "dt": since_split(fx, s), "anchored": true}, nd)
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
		"meridian":
			# issue 3887: two authored arc trees crackle out of the pop (were two code zig-zag ribbons)
			for j in 2:
				piece(fx, s, "mini_arc", str(ARC_KIND["meridian"]), p, fx.rdir(), T + j * 0.06, L * 0.4 / TREE_SHARE, 0.18,
					LOOK.core(s.faction), 1.4, Vector3.ZERO, 1.0)
				burn(fx, 1)
		"glasswrights":
			burn(fx, 10 * 2)   # glass throws no death sparks (fx.spark's own rule): the old streaks drew nothing but rolled
		"chorus":
			# issue 3887: the authored Chorus rupture burst (was a pooled mist sprite)
			DEATH_VFX.emit_chorus_rupture(fx, s, p, Vector3.UP, T, L * 0.3, 0.9)
			burn(fx, 1)
		"sunward":
			# issue 3887: one rising authored ember spray (was a single analytic streak)
			piece(fx, s, "mini_ember", EMBER_KIND, p, Vector3.UP, T, L * 0.2, 0.4,
				fx.spark_colour(s.faction, fx.SparkRole.DEATH), 1.3, Vector3.ZERO, 1.0)
		"hullbreakers":
			spawn_shreds(fx, s, p, Vector3.ZERO, 1)
		"eclipse":
			_implode(fx, s, p, T)
