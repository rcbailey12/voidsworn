extends RefCounted
# Turn-start beats only. The persistent acid mist and ion lock live in FxShip.

const DEATH := preload("res://fx/fx_death.gd")
const PATHS := preload("res://fx/fx_event_paths.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const BOOK := preload("res://fx/layers/book.gd")
const UNSHIELDED_FACTIONS := ["eclipse", "chorus"]
const FIRE_LIFE := 0.62
const STORM_LIFE := 0.45
const STORM_COLOUR := Color(0.30, 0.74, 1.0)
const TIDAL_COLOUR := Color(0.57, 0.35, 1.0)
const RIFT_SHAPES := {"arch": SH.RING_RIFT_ARCH, "scan": SH.RING_RIFT_SCAN, "vent": 7, "bloom": 8, "facet": 9, "fold": 10}


static func play(fx, ship, kind: String, hit: Dictionary) -> void:
	var p: Vector3 = ship.to_world(hit.p)
	var n: Vector3 = ship.dir_world(hit.n)
	var k: float = ship.scale_k()
	match kind:
		"acid": _acid(fx, ship, p, n, k)
		"tidal": _tidal(fx, ship, hit.p, p, n, k)
		"storm": _storm(fx, ship, hit)
		"fire": _fire(fx, ship, p, n, k)


static func _fire(fx, ship, p: Vector3, n: Vector3, k: float) -> void:
	var t: float = fx.now
	var col: Color = ship.fac.damage_glow
	var hot := col.lerp(Color.WHITE, 0.48)
	# Reuse the directional baked vent (colour, flow and thickness), with its hot pass enabled.
	# The plume stays below the intensity that counts as a flash and is in its own picture pool.
	var plume := DEATH.flipbook(fx, p, n, 4.6 * k, "vent", FIRE_LIFE, n * 1.2 * k,
		2.1, "small", ship, true, false, null, "status_fire") as MeshInstance3D
	plume.name = "fx_tick_flame"
	var mat := plume.material_override as ShaderMaterial
	mat.set_shader_parameter("plasma", 1.0)
	mat.set_shader_parameter("min_pixels", 31.0)
	mat.set_shader_parameter("fac_fire", hot)
	mat.set_shader_parameter("fac_mid", col)
	var sooty: bool = ship.faction in ["sunward", "hullbreakers"]
	mat.set_shader_parameter("fac_smoke", 0.12 if sooty else 0.0)
	mat.set_shader_parameter("calm_intensity", 1.2)
	if sooty:
		for i in 5:
			var flow: Vector3 = fx.rcone(n, 0.38)
			fx.sprx(16.0, p, t + i * 0.07, 0.9 + i * 0.10, Color(0.17, 0.16, 0.20), 0.69,
				0.55 * k, 3.1 * k, 8, flow * (2.4 * k), 0.75)
	var mote_kind := 20 if ship.faction == "chorus" else SH.TICK_EMBER
	for i in 9:
		fx.sprx(4.0, p, t + i * 0.037, 0.48 + i * 0.046, col, 2.3,
			0.16 * k, 0.055 * k, mote_kind, fx.rcone(n, 0.70) * (3.5 * k), 1.3)
	fx.light(p + n * k, t, 0.58, 2.7, col, 1, 11.0 * k)


static func _acid(fx, ship, p: Vector3, n: Vector3, k: float) -> void:
	var t: float = fx.now
	var col: Color = ship._acid_colour()
	var pale := col.lerp(Color.WHITE, 0.38)
	# A wet etch lies along the damaged plate. Droplets move out of it, vapour follows late.
	fx.ring(p + n * 0.11 * k, n, t, 0.49, pale, 1.8, 0.36 * k, 1.85 * k, 2, 0.0, 0.0, 28.0)
	fx.sprx(18.0, p + n * 0.19 * k, t, 0.43, col, 1.55, 0.8 * k, 1.1 * k, 18)
	for i in 11:
		var spray: Vector3 = fx.rcone(n, 1.01)
		fx.sprx(4.0, p + n * 0.15 * k, t + i * 0.019, 0.32 + (i % 4) * 0.075, pale, 1.6,
			0.18 * k, 0.09 * k, SH.TICK_DROPLET, spray * (2.0 + (i % 5) * 1.3) * k, 1.3)
	for i in 5:
		fx.sprx(12.0, p + n * 0.21 * k, t + 0.12 + i * 0.065, 0.9, col, 0.5,
			0.53 * k, 2.5 * k, 20, fx.rcone(n, 0.50) * (1.7 * k), 0.6)
	fx.light(p + n * 0.9 * k, t, 0.43, 1.5, col, 1, 8.0 * k)


static func _tidal(fx, ship, local: Vector3, p: Vector3, n: Vector3, k: float) -> void:
	if not fx.well.is_finite():
		return
	var t: float = fx.now
	var pull: Vector3 = fx.well - p
	if pull.length_squared() < 0.01:
		return
	var inward := pull.normalized()
	var reach := minf(pull.length(), 21.0 * k)
	var across := inward.cross(Vector3.UP).normalized()
	var organic: bool = ship.faction == "chorus"
	var mote_col: Color = ship.fac.damage_glow if organic else TIDAL_COLOUR
	var mote_kind := 20 if organic else SH.TICK_EMBER
	var at_hull := PATHS.anchor(ship, local)
	for lane in 3:
		var pts := PackedVector3Array()
		var widths := PackedFloat32Array()
		for i in 11:
			var u := i / 10.0
			var bow := sin(u * PI)
			pts.append(p + inward * (u * reach) + bow * (n * 2.4 + across * (lane - 1) * 1.8) * k)
			widths.append((0.14 + 0.32 * bow) * k)
		fx.event_paths.add(fx, "tidal_stream", pts, widths, TIDAL_COLOUR, TIDAL_COLOUR.lerp(Color.WHITE, 0.42),
			4, 2.5, t + lane * 0.045, t + 0.76, at_hull)
	# Soft stress on the plating, not a shield ring or an extra shield pool.
	fx.ring(p + n * 0.12 * k, n, t, 0.69, TIDAL_COLOUR, 1.35, 0.5 * k, 2.3 * k, 2, 0.0, 0.0, 35.0)
	for i in 8:
		fx.sprx(4.0, p + n * 0.16 * k, t + i * 0.045, 0.5, mote_col, 2.0,
			0.22 * k, 0.10 * k, mote_kind, (inward * 16.0 + n * 4.0 + fx.rdir() * 1.8) * k, 0.6)


static func _storm(fx, ship, sample: Dictionary) -> void:
	# Storm ticks are delivered only on storm hexes: the upper cloud bank is over that hex.
	# This is the ship strike, not the terrain's independent, baked cloud-to-cloud bolts.
	var centre: Vector3 = ship.root.global_position
	var cloud := centre + Vector3(-5.5, 13.0, -3.5)
	var inv: Transform3D = ship.xf().affine_inverse()
	var local_cloud := inv * cloud
	var face: Dictionary = ship.hull.surface(ship.hull.core, (local_cloud - ship.hull.core).normalized())
	var contact: Dictionary = face if not face.is_empty() else sample
	var p: Vector3 = ship.to_world(contact.p)
	var n: Vector3 = ship.dir_world(contact.n)
	var local: Vector3 = contact.p
	var t: float = fx.now
	# A negative fraction means no pool snapshot yet, not an empty shield.
	if ship._shield_mat != null and (ship._shield_fraction > 0.0 or (ship._shield_fraction < 0.0 and ship.shielded)):
		var shield: Dictionary = ship.shield_point(cloud)
		p = shield.p
		n = shield.n
		local = inv * p
		ship.shield_hit(fx, shield.local, t, 0.55, 14.0, STORM_LIFE, 1.0)
	var colour: Color = ship.fac.damage_glow if ship.faction == "eclipse" else STORM_COLOUR
	var core := colour.lerp(Color.WHITE, 0.61)
	var k: float = ship.scale_k()
	var path := PackedVector3Array([cloud])
	var widths := PackedFloat32Array([0.18])
	# Fixed zig-zag stations with local RNG jitter. The silhouette is stable while light chases through it.
	var side := (p - cloud).cross(Vector3.UP).normalized()
	for i in range(1, 8):
		var u := i / 8.0
		var jog: float = (1.0 if i % 2 else -1.0) * fx.rng.randf_range(0.62, 1.65)
		path.append(cloud.lerp(p, u) + side * jog + Vector3.FORWARD * fx.rng.randf_range(-0.66, 0.66))
		widths.append(0.41 - u * 0.10)
	path.append(p)
	widths.append(0.20)
	fx.event_paths.add(fx, "storm_arc", path, widths, colour, core, 4, 4.5, t, t + STORM_LIFE, Callable(), PATHS.anchor(ship, local))
	for i in 2:
		var fork: Vector3 = path[2 + i * 2]
		var branch := PackedVector3Array([fork, fork.lerp(p, 0.22) + side * (2.0 - i * 4.0),
			fork.lerp(p, 0.52) + side * (3.75 - i * 7.5)])
		fx.event_paths.add(fx, "storm_fork", branch, PackedFloat32Array([0.20, 0.19, 0.025]),
			colour, core, 4, 2.4, t + 0.016 + i * 0.028, t + 0.32)
	fx.sprx(15.0, p + n * 0.15, t, 0.29, core, 2.3, 0.55 * k, 1.25 * k, 18)
	fx.light(p + n * 0.7, t, STORM_LIFE, 2.0, colour, 1, 11.0 * k)


static func _valid_ship(fx, ship) -> bool:
	return fx != null and ship != null and not ship.dead and not ship.gone and ship.hull != null and is_instance_valid(ship.root)


static func _rift_shape(look: Dictionary) -> int:
	return int(RIFT_SHAPES.get(str(look.get("rift_shape", "arch")), SH.RING_RIFT_ARCH))


static func _surface_anchor(ship) -> Dictionary:
	if not ship.hull.sp.is_empty():
		return ship.hull.random_sample(1, 1.2)
	return {"p": ship.hull.core, "n": Vector3.UP}


static func _log_cue(fx, row: Dictionary) -> void:
	if not fx.dstate.get("hit_logging", false):
		return
	var log: Array = fx.dstate.get_or_add("hit_log", [])
	log.append(row)


# Issue 4127 (#020): hull regeneration pulse (Eclipse living-metal violet/gold lattice, Chorus organic bloom,
# or faction repair wash) anchored on the ship using authored flipbooks and faction_looks.json palettes (RULEBOOK 6.9a).
static func hull_regen_pulse(fx, ship, faction: String, amount: float) -> void:
	if not _valid_ship(fx, ship):
		return
	var fac_id := faction if not faction.is_empty() else str(ship.faction)
	var look := FLOOK.of(fac_id)
	var calm := 0.60 if fx.reduce_flashing else 1.0
	var t: float = fx.now
	var k: float = maxf(float(ship.scale_k()), 0.1)
	var hull_len: float = maxf(float(ship.hull.L), 4.0)
	var mag := clampf(0.85 + log(maxf(amount, 1.0) + 1.0) * 0.22, 0.85, 1.55)
	var p: Vector3 = ship.to_world(ship.hull.core)
	var up: Vector3 = ship.dir_world(Vector3.UP)
	var bow: Vector3 = ship.dir_world(Vector3.RIGHT)
	var primary_col := FLOOK.core(fac_id)
	if fac_id == "chorus":
		primary_col = FLOOK.weapon(fac_id)
	var raw_acc: Variant = look.get("accent")
	var accent_col: Color = raw_acc if raw_acc is Color else primary_col.lerp(Color.WHITE, 0.42)
	var shape := _rift_shape(look)
	var anchor: Node3D = ship._dmg_root if is_instance_valid(ship._dmg_root) else ship.root

	COMBAT_VFX.draw(fx, "wpn_impact_energy_core", p, up, t, maxf(hull_len * 0.30, 2.8 * k) * mag, 0.54,
		primary_col, 0.92 * calm, Vector3.ZERO, 0.72, 16.0, anchor, false)
	fx.ring(p - bow * hull_len * 0.35, bow, t, 0.62, primary_col, 1.45 * calm,
		hull_len * 0.22 * mag, hull_len * 0.42 * mag, shape, hull_len * 0.95, 0.6, 28.0)
	fx.ring(p, up, t + 0.08, 0.58, accent_col, 1.15 * calm,
		hull_len * 0.25, hull_len * 0.62 * mag, shape, 0.0, 0.0, 32.0)
	if fac_id == "eclipse":
		if BOOK.has("lw_muzzle_coil_gauss"):
			BOOK.draw(fx, "lw_muzzle_coil_gauss", p, bow, t + 0.04, 2.4 * k * mag, 0.56, accent_col, 1.15 * calm)
		fx.dst(p, t, 0.42, hull_len * 0.18, hull_len * 0.52, 1, 0.22 * calm)
	elif fac_id == "chorus":
		for i in 6:
			var sample := _surface_anchor(ship)
			var sp: Vector3 = ship.to_world(sample["p"])
			var sn: Vector3 = ship.dir_world(sample["n"])
			fx.sprx(12.0, sp + sn * 0.18 * k, t + i * 0.05, 0.72, primary_col, 0.75 * calm,
				0.48 * k * mag, 1.75 * k * mag, 20, (sn * 1.4 + up * 0.8) * k, 0.75)
	else:
		if BOOK.has("lw_muzzle_ring"):
			BOOK.draw(fx, "lw_muzzle_ring", p, up, t + 0.04, 2.2 * k * mag, 0.52, accent_col, 1.0 * calm)
	fx.light(p + up * 1.4 * k, t, 0.62, 2.2 * calm * mag, primary_col, 1, maxf(hull_len * 0.85, 10.0 * k))
	_log_cue(fx, {"what": "hull_regen", "fam": fac_id, "faction": fac_id, "amount": amount, "t": t})


# Issue 4127 (#020): shield regeneration shimmer across the faction shield cage using authored ripple bakes (RULEBOOK 6.9a).
static func shield_regen_pulse(fx, ship, faction: String) -> bool:
	if not _valid_ship(fx, ship):
		return false
	var fac_id := faction if not faction.is_empty() else str(ship.faction)
	if fac_id in UNSHIELDED_FACTIONS or str(ship.faction) in UNSHIELDED_FACTIONS:
		return false
	if not bool(ship.get("shielded")) or ship.get("_shield_mat") == null:
		return false
	var look := FLOOK.of(fac_id)
	var calm := 0.60 if fx.reduce_flashing else 1.0
	var t: float = fx.now
	var k: float = maxf(float(ship.scale_k()), 0.1)
	var scol := FLOOK.shield(fac_id)
	var raw_edge: Variant = look.get("shield_edge")
	var rim_col: Color = raw_edge if raw_edge is Color else scol.lerp(Color.WHITE, 0.42)
	var shape := _rift_shape(look)
	var sc_local: Vector3 = ship.hull.shield_centre()
	var rad: Vector3 = ship.hull.shield_radii()
	var p: Vector3 = ship.to_world(sc_local)
	var up: Vector3 = ship.dir_world(Vector3.UP)
	var bow: Vector3 = ship.dir_world(Vector3.RIGHT)
	var span := maxf(rad.x, maxf(rad.z, float(ship.hull.L) * 0.55))

	var frac := maxf(float(ship._shield_fraction), 0.35)
	ship.shield_hit(fx, Vector3(rad.x * 0.6, rad.y * 0.4, 0.0), t, 0.65 * calm, span * 1.35, 0.65, frac)
	var ripple_lo := 2.2 * k
	var ripple_hi := maxf(6.4 * k, ripple_lo)
	COMBAT_VFX.draw(fx, "shield_impact_ripple", p + up * rad.y * 0.85, up, t,
		clampf(span * 0.72, ripple_lo, ripple_hi), 0.54, scol, 1.05 * calm, Vector3.ZERO, 0.82, 16.0, null, false, ship, true)
	fx.ring(p, up, t, 0.58, scol, 1.55 * calm, span * 1.35, span * 0.92, shape, 0.0, 0.0, 34.0)
	fx.ring(p, bow, t + 0.06, 0.52, rim_col, 1.15 * calm, span * 0.85, span * 1.12, shape, 0.0, 0.0, 26.0)
	fx.light(p + up * maxf(rad.y, 1.2 * k), t, 0.56, 2.0 * calm, scol, 1, span * 1.8)
	_log_cue(fx, {"what": "shield_regen", "fam": fac_id, "faction": fac_id, "t": t})
	return true


# Issue 4127 (#020): immediate status application cues (acid, shred, pyre, burning) anchored on real hull plating.
static func status_apply_cue(fx, ship, status_kind: String) -> void:
	if not _valid_ship(fx, ship):
		return
	var sk := status_kind.to_lower().strip_edges()
	var fac_id := str(ship.faction)
	var calm := 0.60 if fx.reduce_flashing else 1.0
	var t: float = fx.now
	var k: float = maxf(float(ship.scale_k()), 0.1)
	var sample := _surface_anchor(ship)
	var p: Vector3 = ship.to_world(sample["p"])
	var n: Vector3 = ship.dir_world(sample["n"])
	var anchor: Node3D = ship._dmg_root if is_instance_valid(ship._dmg_root) else ship.root

	match sk:
		"acid":
			_acid(fx, ship, p, n, k)
			COMBAT_VFX.draw(fx, "wpn_impact_energy_core", p + n * 0.16 * k, n, t, 2.8 * k, 0.44,
				ship._acid_colour(), 0.95 * calm, Vector3.ZERO, 0.80, 14.0, anchor, false)
		"shred":
			var shred_col := FLOOK.core(fac_id).lerp(Color(1.0, 0.62, 0.24), 0.35)
			if fac_id in ["eclipse", "chorus", "glasswrights"]:
				shred_col = FLOOK.core(fac_id)
			COMBAT_VFX.draw(fx, "wpn_impact_kinetic_core", p + n * 0.14 * k, n, t, 3.0 * k, 0.44,
				shred_col, 1.15 * calm, n * 0.6 * k * fx.unit, 0.90, 16.0, anchor, false)
			if fac_id == "eclipse":
				fx.motes(p + n * 0.10 * k, n, t + 0.02, fac_id, 2.8 * k, 0.9)   # issue 4154: obsidian throws no threads
				fx.rng.randf()   # the thread card's draw
			elif BOOK.has("lw_impact_threads_macro"):
				BOOK.draw(fx, "lw_impact_threads_macro", p + n * 0.10 * k, n, t + 0.02, 3.8 * k, 0.46, shred_col, 1.35 * calm)
			fx.ring(p + n * 0.12 * k, n, t, 0.46, shred_col, 1.55 * calm, 0.45 * k, 2.5 * k, 2, 0.0, 0.0, 28.0)
			fx.light(p + n * 0.8 * k, t, 0.40, 2.0 * calm, shred_col, 1, 9.0 * k)
		"pyre":
			var pyre_col: Color = ship.fac.damage_glow if fac_id == "eclipse" else Color(1.0, 0.46, 0.14)
			var pyre_hot := pyre_col.lerp(Color.WHITE, 0.55)
			_fire(fx, ship, p, n, k * 1.15)
			COMBAT_VFX.draw(fx, "wpn_impact_energy_core", p + n * 0.18 * k, n, t, 3.4 * k, 0.48,
				pyre_col, 1.25 * calm, Vector3.ZERO, 0.92, 16.0, anchor, false)
			fx.ring(p + n * 0.14 * k, n, t, 0.52, pyre_hot, 1.65 * calm, 0.5 * k, 3.2 * k, 1, 0.0, 0.0, 32.0)
			fx.light(p + n * 1.0 * k, t, 0.54, 2.6 * calm, pyre_col, 0, 12.0 * k)
		"burning":
			_fire(fx, ship, p, n, k * 1.25)
			var plume_lo := 1.6 * k
			var plume_hi := maxf(float(ship.hull.L) * 0.36, plume_lo)
			var plume_sz := clampf(3.6 * k, plume_lo, plume_hi)
			COMBAT_VFX.draw(fx, "heavy_hit_breach_plume", p + n * 0.14 * k, n, t + 0.05, plume_sz, 1.15,
				ship.fac.damage_glow, 1.15 * calm, n * 0.65 * k * fx.unit, 0.85, 14.0, anchor, false)
			fx.ring(p + n * 0.14 * k, n, t, 0.48, ship.fac.damage_glow, 1.45 * calm, 0.45 * k, 2.8 * k, 1, 0.0, 0.0, 28.0)
			fx.light(p + n * 0.9 * k, t, 0.56, 2.5 * calm, ship.fac.damage_glow, 1, 11.0 * k)
		_:
			var fallback_col := FLOOK.core(fac_id)
			fx.ring(p + n * 0.12 * k, n, t, 0.42, fallback_col, 1.25 * calm, 0.4 * k, 2.0 * k, 2, 0.0, 0.0, 22.0)
			fx.light(p + n * 0.8 * k, t, 0.36, 1.6 * calm, fallback_col, 1, 8.0 * k)
	_log_cue(fx, {"what": "status_apply", "fam": sk, "status": sk, "faction": fac_id, "t": t})
