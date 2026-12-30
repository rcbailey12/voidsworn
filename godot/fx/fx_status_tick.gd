extends RefCounted
# Turn-start beats only. The persistent acid mist and ion lock live in FxShip.

const DEATH := preload("res://fx/fx_death.gd")
const PATHS := preload("res://fx/fx_event_paths.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const BOOK := preload("res://fx/layers/book.gd")
const SPECIAL := preload("res://fx/fx_special.gd")
const UNSHIELDED_FACTIONS := ["eclipse", "chorus"]
const FIRE_LIFE := 0.62
const STORM_LIFE := 0.45
const STORM_COLOUR := Color(0.30, 0.74, 1.0)
const TIDAL_COLOUR := Color(0.57, 0.35, 1.0)


static func play(fx, ship, kind: String, hit: Dictionary) -> void:
	var p: Vector3 = ship.to_world(hit.p)
	var n: Vector3 = ship.dir_world(hit.n)
	var k: float = ship.scale_k()
	match kind:
		"acid": _acid(fx, ship, p, n, k)
		"tidal": _tidal(fx, ship, hit.p, p, n, k)
		"storm": _storm(fx, ship, hit)
		"fire": _fire(fx, ship, p, n, k)


# Issue 4197: the code-drawn rings and sprites these beats used to draw are baked cards now (RULEBOOK 6.9a). The cards draw
# their own seeds, so each beat puts fx.rng back where the old drawing left it: every later effect keeps its path.
static func _settle(fx, from_state: int, draws: int) -> void:
	fx.rng.state = from_state
	for i in draws:
		fx.rng.randf()


static func _anchor(ship) -> Node3D:
	return ship._dmg_root if is_instance_valid(ship._dmg_root) else ship.root


static func _fire(fx, ship, p: Vector3, n: Vector3, k: float, plume_on := true) -> void:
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
	var rng_keep: int = fx.rng.state
	if sooty and plume_on:
		COMBAT_VFX.draw(fx, "heavy_hit_breach_plume", p + n * 0.12 * k * fx.unit, n, t + 0.07, 3.1 * k, 1.1,
			col, 0.95, n * 0.6 * k * fx.unit, 0.62, 14.0, _anchor(ship), false)
	fx.motes(p, n, t + 0.02, ship.faction, 2.6 * k, 0.9, 1.0, col)
	_settle(fx, rng_keep, 42 if sooty else 27)
	fx.light(p + n * k, t, 0.58, 2.7, col, 1, 11.0 * k)


static func _acid(fx, ship, p: Vector3, n: Vector3, k: float) -> void:
	var t: float = fx.now
	var col: Color = ship._acid_colour()
	var pale := col.lerp(Color.WHITE, 0.38)
	var rng_keep: int = fx.rng.state
	# A wet etch lies along the damaged plate. Wet tissue spatter leaves it, vapour follows late on a hull that can fume.
	BOOK.draw_attached(fx, "lw_muzzle_heat", ship, p + n * 0.06 * k * fx.unit, n, t, 1.5 * k, 0.49, pale, 1.2, 0.9, 0.0, 14.0)
	fx.motes(p, n, t + 0.01, "chorus", 2.6 * k, 0.8, 1.0, pale)
	if ship.acid_vapour_allowed():
		BOOK.FXW._burst(fx, p + n * 0.3 * k * fx.unit, n, t + 0.12, 2.1 * k, "cool", 0.9, col, 0.5, 12.0, n * 1.2 * k * fx.unit, 0.42)
	_settle(fx, rng_keep, 50)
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
	var rng_keep: int = fx.rng.state
	BOOK.draw_attached(fx, "lw_muzzle_heat", ship, p + n * 0.08 * k * fx.unit, n, t, 1.9 * k, 0.69, TIDAL_COLOUR, 1.25, 0.9, 0.0, 16.0)
	# Metal hulls shed their own splinters right after this (fx_ship.tick_flare). Flesh and glass give theirs up here.
	if organic:
		fx.motes(p, (inward + n * 0.3).normalized(), t, ship.faction, 2.8 * k, 0.9, 1.0, ship.fac.damage_glow, inward * 5.0 * k * fx.unit)
	elif ship.faction == "glasswrights":
		BOOK.draw(fx, "lw_impact_glints", p, (inward + n * 0.3).normalized(), t, 2.4 * k, 0.55, TIDAL_COLOUR.lerp(Color.WHITE, 0.3),
			1.3, inward * 4.0 * k * fx.unit, 0.95, 1.0, 10.0)
	_settle(fx, rng_keep, 25)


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
	BOOK.draw(fx, "lw_shield_arc_gauss", p + n * 0.15 * fx.unit, n, t, 2.0 * k, 0.34, core, 1.7 * (0.6 if fx.reduce_flashing else 1.0), Vector3.ZERO, 0.95, 1.0, 15.0)
	fx.light(p + n * 0.7, t, STORM_LIFE, 2.0, colour, 1, 11.0 * k)


static func _valid_ship(fx, ship) -> bool:
	return fx != null and ship != null and not ship.dead and not ship.gone and ship.hull != null and is_instance_valid(ship.root)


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
# or faction repair wash) from authored flipbooks and faction_looks.json palettes (RULEBOOK 6.9a). Issue 4197: it plays on the
# ship's own wounds (SPECIAL.wound_sites), never as rings round the middle of the hull.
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
	var up: Vector3 = ship.dir_world(Vector3.UP)
	var rng_keep: int = fx.rng.state
	var primary_col := FLOOK.core(fac_id)
	if fac_id == "chorus":
		primary_col = FLOOK.weapon(fac_id)
	var raw_acc: Variant = look.get("accent")
	var accent_col: Color = raw_acc if raw_acc is Color else primary_col.lerp(Color.WHITE, 0.42)
	var anchor := _anchor(ship)
	var sites: Array = SPECIAL.wound_sites(ship, 3)
	if fac_id == "chorus":
		for i in 6:
			var sample := _surface_anchor(ship)   # living hulls bloom over the skin as well as on the wounds
			if i % 2 == 0:
				fx.motes(ship.to_world(sample["p"]), ship.dir_world(sample["n"]), t + i * 0.05, fac_id, 1.7 * k * mag, 0.9, 0.75 * calm)
	for i in sites.size():
		var p: Vector3 = ship.to_world(sites[i]["p"])
		var n: Vector3 = ship.dir_world(sites[i]["n"])
		var at := t + i * 0.08
		COMBAT_VFX.draw(fx, "wpn_impact_energy_core", p + n * 0.12 * k * fx.unit, n, at, 2.0 * k * mag, 0.54,
			primary_col, 0.85 * calm, Vector3.ZERO, 0.72, 14.0, anchor, false)
		BOOK.draw_attached(fx, "lw_muzzle_coil_gauss" if fac_id == "eclipse" else "lw_muzzle_ring", ship, p + n * 0.2 * k * fx.unit, n,
			at + 0.04, 1.4 * k * mag, 0.50, accent_col, 1.1 * calm, 0.8, 1.0, 10.0)
		if i == 0:
			fx.light(p + n * 1.4 * k * fx.unit, t, 0.62, 2.2 * calm * mag, primary_col, 1, maxf(hull_len * 0.85, 10.0 * k))
	if sites.is_empty():   # a hull with no plating to sample still answers with its light
		fx.light(ship.to_world(ship.hull.core) + up * 1.4 * k, t, 0.62, 2.2 * calm * mag, primary_col, 1, maxf(hull_len * 0.85, 10.0 * k))
	_settle(fx, rng_keep, 8 if fac_id == "chorus" else 3)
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
	var calm := 0.60 if fx.reduce_flashing else 1.0
	var t: float = fx.now
	var k: float = maxf(float(ship.scale_k()), 0.1)
	var scol := FLOOK.shield(fac_id)
	var rng_keep: int = fx.rng.state
	var sc_local: Vector3 = ship.hull.shield_centre()
	var rad: Vector3 = ship.hull.shield_radii()
	var p: Vector3 = ship.to_world(sc_local)
	var up: Vector3 = ship.dir_world(Vector3.UP)
	var span := maxf(rad.x, maxf(rad.z, float(ship.hull.L) * 0.55))

	var frac := maxf(float(ship._shield_fraction), 0.35)
	ship.shield_hit(fx, Vector3(rad.x * 0.6, rad.y * 0.4, 0.0), t, 0.65 * calm, span * 1.35, 0.65, frac)
	var ripple_lo := 2.2 * k
	var ripple_hi := maxf(6.4 * k, ripple_lo)
	COMBAT_VFX.draw(fx, "shield_impact_ripple", p + up * rad.y * 0.85, up, t,
		clampf(span * 0.72, ripple_lo, ripple_hi), 0.54, scol, 1.05 * calm, Vector3.ZERO, 0.82, 16.0, null, false, ship, true)
	_settle(fx, rng_keep, 2)   # the fitted cage and its baked ripple carry it: no flat rings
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
	var anchor := _anchor(ship)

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
			fx.rng.randf()   # the retired ring's draw
			fx.light(p + n * 0.8 * k, t, 0.40, 2.0 * calm, shred_col, 1, 9.0 * k)
		"pyre":
			var pyre_col: Color = ship.fac.damage_glow if fac_id == "eclipse" else Color(1.0, 0.46, 0.14)
			_fire(fx, ship, p, n, k * 1.15)
			COMBAT_VFX.draw(fx, "wpn_impact_energy_core", p + n * 0.18 * k, n, t, 3.4 * k, 0.48,
				pyre_col, 1.25 * calm, Vector3.ZERO, 0.92, 16.0, anchor, false)
			fx.rng.randf()   # the retired ring's draw
			fx.light(p + n * 1.0 * k, t, 0.54, 2.6 * calm, pyre_col, 0, 12.0 * k)
		"burning", "fire":   # issue 4554: the rules name one status both ways
			_fire(fx, ship, p, n, k * 1.25, false)   # B21A: the application supplies its own plume.
			if FLOOK.smoke(fac_id) > 0.0:   # a Glasswright hull never smokes (deaths_and_hits.md)
				var sooty := fac_id in ["sunward", "hullbreakers"]
				# Even on tiny hulls the catch must be at least 1.25 times the normal burn tick.
				var lo := 3.1 * 1.25 * k if sooty else 1.6 * k
				var size := clampf((4.6 if sooty else 3.6) * k, lo, maxf(float(ship.hull.L) * 0.36, lo))
				COMBAT_VFX.draw(fx, "heavy_hit_breach_plume", p + n * 0.14 * k, n, t + 0.05, size, 1.25 if sooty else 1.15,
					ship.fac.damage_glow, 1.15 * calm, n * 0.65 * k * fx.unit, 0.92 if sooty else 0.85, 14.0, anchor, false)
			fx.rng.randf()   # the retired ring's draw
			fx.light(p + n * 0.9 * k, t, 0.56, 2.5 * calm, ship.fac.damage_glow, 1, 11.0 * k)
		"fold":
			if BOOK.has("lw_muzzle_ring"): fx.rng.randf()
			ship._fold.spend(fx, ship)
		_:
			var fallback_col := FLOOK.core(fac_id)
			BOOK.draw_attached(fx, "lw_muzzle_ring", ship, p + n * 0.12 * k * fx.unit, n, t, 1.5 * k, 0.42, fallback_col, 1.25 * calm, 0.85, 1.0, 14.0)
			fx.light(p + n * 0.8 * k, t, 0.36, 1.6 * calm, fallback_col, 1, 8.0 * k)
	_log_cue(fx, {"what": "status_apply", "fam": sk, "status": sk, "faction": fac_id, "t": t})
