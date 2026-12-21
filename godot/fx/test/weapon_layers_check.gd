extends SceneTree
# Headless checks route real volleys and step their effect clock. Visibility at
# the two battle cameras is a separate look-bench check, not a dummy-render claim.
const GUARD := preload("res://tools/ci/check_guard.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const BOOK := preload("res://fx/layers/book.gd")
const WW := preload("res://fx/weapon_weight.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const CHANNELS := {"atlas": "color", "motion": "flow", "thickness": "thickness"}
var failures := 0


class RecordFX extends "res://fx/fx.gd":
	var streaks: Array = []
	var streak_cols: Array = []
	var spark_times: Array[float] = []
	var sprites: Array = []
	var rings: Array = []
	var flashes: Array = []

	func flight_streak(p: Vector3, t: float, life: float, col: Color, i: float, length: float, w: float, kind: int, vel: Vector3,
			drag := 0.0, acc := 0.0, wpx := 0.0, lpx := 0.0, contact_at := 0.0) -> void:
		streaks.append(kind)
		streak_cols.append({"kind": kind, "col": col})
		super.flight_streak(p, t, life, col, i, length, w, kind, vel, drag, acc, wpx, lpx, contact_at)

	func spark(p: Vector3, t: float, life: float, faction: String, intensity: float, shutter: float, width: float,
			vel: Vector3, drag := 0.0, wpx := 0.0, lpx := 0.0, role := SparkRole.HULL, tint := Color.TRANSPARENT) -> void:
		var before: int = pools["stk"].emitted
		super.spark(p, t, life, faction, intensity, shutter, width, vel, drag, wpx, lpx, role, tint)
		if pools["stk"].emitted > before:
			spark_times.append(t)

	func _emit_spr(p: Vector3, t: float, life: float, col: Color, i: float, s0: float, s1: float, kind: int, vel := Vector3.ZERO,
			drag := 0.0, spin := 0.0, acc := 0.0, px := 0.0, contact_at := 0.0) -> void:
		var before: int = pools["smk"].emitted
		super._emit_spr(p, t, life, col, i, s0, s1, kind, vel, drag, spin, acc, px, contact_at)
		sprites.append({"kind": kind, "life": life, "col": col, "smoke": pools["smk"].emitted > before})

	func flash_at(p: Vector3, t: float, size: float, px := 0.0, life := FLASH_WINDOW, yield_last := false, hero := false) -> bool:
		var allowed := super.flash_at(p, t, size, px, life, yield_last, hero)
		flashes.append([p, allowed, life])
		return allowed

	func ring(p: Vector3, n: Vector3, t: float, life: float, col: Color, i: float, s0: float, s1: float, kind: int,
			speed := 0.0, drag := 0.0, px := 0.0, seed_override := -1.0) -> void:
		rings.append([p, kind])
		super.ring(p, n, t, life, col, i, s0, s1, kind, speed, drag, px, seed_override)


func _init() -> void:
	GUARD.arm(self, "weapon_layers_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _fx(calm := false) -> RecordFX:
	var fx := RecordFX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "reduce_flashing": calm})
	fx.rng.seed = 23
	# issue 2194: a nonzero start proves no check leans on the clock beginning at zero
	fx.now = 5.0
	return fx


func _volley(fx: RecordFX, kind: String, id: String, faction: String, pd := false, distance := 68.0) -> Dictionary:
	return WEAP.volley_points(fx, Vector3.ZERO, kind, Vector3(distance, 0, 0),
		{"weapon_id": id, "faction": faction, "shots": [not pd], "pd": int(pd)})


func _sprites(fx: RecordFX, kind: int) -> Array:
	return fx.sprites.filter(func(row: Dictionary) -> bool: return row["kind"] == kind)


func _same_hue(col: Color, palette: Color) -> bool:
	return col.b > 0.0 and palette.b > 0.0 and is_equal_approx(col.r / col.b, palette.r / palette.b) \
		and is_equal_approx(col.g / col.b, palette.g / palette.b)


func _advance(fx: RecordFX, target: float) -> void:
	while fx.now + 0.00001 < target:
		fx.step(1.0 / 60.0)


func _bolts() -> void:
	var rows := [
		["battery", "hbattery", "sunward", WEAP.BOLT_SHELL, true],
		["battery", "autocannon", "meridian", WEAP.BOLT_SHELL, true],
		["battery", "turret", "hullbreakers", WEAP.BOLT_SCRAP, true],
		["battery", "scatter", "hullbreakers", WEAP.BOLT_SCRAP, true],
		["battery", "turret", "sunward", WEAP.BOLT_ENERGY, true],
		["battery", "shard", "glasswrights", WEAP.BOLT_CRYSTAL, true],
		["battery", "laser", "meridian", WEAP.BOLT_PLASMA, false],
		["battery", "turbo", "eclipse", WEAP.BOLT_PLASMA, false],
		["flak", "flak", "hullbreakers", WEAP.BOLT_SHELL, true],
		["flak", "flak", "meridian", WEAP.BOLT_ENERGY, true],
		["flak", "flak", "glasswrights", WEAP.BOLT_CRYSTAL, true],
		["flak", "gsentry", "eclipse", WEAP.BOLT_ENERGY, true],
		["flak", "spores", "chorus", WEAP.BOLT_BIO, false],
		["bio", "bioplasma", "chorus", WEAP.BOLT_BIO, false],
		["sq", "guns", "sunward", WEAP.BOLT_SHELL, true],
		["sq", "bombs", "sunward", WEAP.BOLT_BOMB, false],
		["sq", "sporeb", "chorus", WEAP.BOLT_BIO, false],
	]
	for row in rows:
		var fx := _fx()
		var res := _volley(fx, row[0], row[1], row[2])
		var shots := [] if row[4] else _sprites(fx, row[3])
		var expected: bool = fx.streaks.has(row[3]) if row[4] else not shots.is_empty()
		_check(expected and res.get("impacts", []).size() == 1, "%s %s emits its layered projectile" % [row[2], row[1]])
		if row[4]:
			var streak_rows: Array = fx.streak_cols.filter(func(r: Dictionary) -> bool: return int(r["kind"]) == int(row[3]))
			_check(not streak_rows.is_empty() and _same_hue(streak_rows[0]["col"], FLOOK.weapon(row[2])),
				"%s %s keeps its tracer tint" % [row[2], row[1]])
		if not shots.is_empty():
			var palette := WEAP.PLASMA_COL if row[3] == WEAP.BOLT_PLASMA else FLOOK.weapon(row[2])
			_check(_same_hue(shots[0]["col"], palette), "%s %s keeps its bolt tint" % [row[2], row[1]])
		if row[1] == "bombs":
			_check(_sprites(fx, 23).is_empty(), "bomb is not the craft silhouette sprite")
		fx.free()


func _plasma_palette() -> void:
	# R46 applies to both weapons, even for factions whose own energy is orange or violet.
	for faction in ["sunward", "eclipse"]:
		for weapon in ["laser", "turbo"]:
			var fx := _fx()
			var res := _volley(fx, "battery", weapon, faction)
			var label := "%s %s" % [faction, weapon]
			for profile in [WEAP.BOLT_PLASMA, WEAP.MUZZLE_ENERGY]:
				var layers := _sprites(fx, profile)
				_check(not layers.is_empty() and _same_hue(layers[0]["col"], WEAP.PLASMA_COL),
					"%s uses light blue for sprite %d" % [label, profile])
			var fire: float = fx.now + float(res["fires"][0])
			var lights: Array = fx._lev.filter(func(light: Array) -> bool: return is_equal_approx(light[1], fire))
			_check(lights.size() == (2 if weapon == "turbo" else 1) and lights.all(
				func(light: Array) -> bool: return _same_hue(light[4], WEAP.PLASMA_COL)), "%s has light-blue firing lights" % label)
			if weapon == "turbo":
				var shimmer := _sprites(fx, 18)
				_check(shimmer.size() == 3 and shimmer.all(func(layer: Dictionary) -> bool: return _same_hue(layer["col"], WEAP.PLASMA_COL)),
					"%s has light-blue heat shimmer" % label)
			fx.free()


func _muzzles() -> void:
	for row in [["battery", "turret", "sunward", WEAP.MUZZLE_ENERGY], ["battery", "shard", "glasswrights", WEAP.MUZZLE_CRYSTAL],
			["battery", "turbo", "eclipse", WEAP.MUZZLE_ENERGY], ["battery", "autocannon", "hullbreakers", WEAP.MUZZLE_BALLISTIC],
			["flak", "flak", "hullbreakers", WEAP.MUZZLE_BALLISTIC], ["bio", "bioplasma", "chorus", WEAP.MUZZLE_BIO]]:
		var fx := _fx(true)
		var res := _volley(fx, row[0], row[1], row[2], false, 108.0)
		var fire: float = fx.now + float(res["fires"][0])
		_advance(fx, fire + 0.09)
		var layers := _sprites(fx, row[3])
		_check(not layers.is_empty() and float(layers[0]["life"]) <= 0.25, "%s has a short muzzle sheath" % row[1])
		var vent := false
		for child in fx.get_children():
			vent = vent or child.name.begins_with("fx_weapon_vent") or child.name.begins_with("fx_weapon_muzzle")
		if row[3] != WEAP.MUZZLE_BALLISTIC:
			_check(not vent and not fx.spark_times.any(func(t: float) -> bool: return t <= fx.now),
				"%s muzzle throws no ballistic vent or metal sparks" % row[1])
		if row[3] != WEAP.MUZZLE_BIO:
			_check(fx.flashes.is_empty(), "%s muzzle core asks for no flash budget" % row[1])
		fx.free()


func _muzzle_budget() -> void:
	# issue 2194: the light-gun core is bright on purpose, but its pulse must not book a flash. Before this, each
	# autocannon and flak pulse sat at 4.2, over FLASH_I 4.0, and crowded out the impact and death flashes.
	for row in [["battery", "autocannon", "hullbreakers"], ["battery", "autocannon", "meridian"],
			["flak", "flak", "hullbreakers"], ["flak", "flak", "meridian"], ["flak", "flak", "glasswrights"]]:
		var fx := _fx()
		var before: int = fx.flash_log.size()
		var res := _volley(fx, row[0], row[1], row[2], false, 108.0)
		_advance(fx, fx.now + float(res["fires"][0]) + 0.09)
		_check(fx.flash_log.size() == before, "%s muzzle pulses spend no flash budget" % row[1])
		fx.free()


func _ordnance() -> void:
	var saved := WEAP._old_casing
	for variant in [["startorp", "glasswrights", false], ["htorp", "hullbreakers", false], ["torp", "sunward", false], ["torp", "sunward", true],
			["htorp", "hullbreakers", true]]:
		var fx := _fx()
		WEAP._old_casing = variant[2]
		_volley(fx, "torp", variant[0], variant[1])
		WEAP._old_casing = saved
		var p: Dictionary = fx.dstate["proj"][0]
		var body: Node3D = p["mesh"]
		var corona := body.get_node_or_null("corona") as MeshInstance3D
		_advance(fx, lerpf(p["lt"], p["t0"], 0.5))
		if variant[0] == "startorp":
			_check(corona != null and not corona.visible and body.visible, "star corona is off during the launch slide")
		if variant[2]:
			_check(not body.has_meta("kit") and body.has_meta("exhaust"), "%s reaches the procedural fallback body" % variant[0])
		elif variant[0] == "htorp":
			_check(body.has_meta("kit"), "the kit rocket takes the same smoke route as the fallback")
		_advance(fx, float(p["t0"]) + 0.22)
		_check(not body.has_meta("baked_body") and not body.has_meta("baked_star_tail") and not p.has("baked_wake"),
			"%s keeps Wave 2 off by default" % variant[0])
		if variant[0] == "startorp":
			_check(corona != null and corona.visible and corona.global_position.is_equal_approx(body.global_position),
				"ignited star corona stays on the existing body")
		else:
			_check(p.has("trail") and (p["trail"]["hist"] as Array).size() >= 2 and (p["trail"]["mi"] as MeshInstance3D).visible,
				"%s has a live nozzle wake (fallback %s)" % [variant[0], variant[2]])
		if variant[0] == "htorp":
			var smoke := _sprites(fx, SH.ROCKET_SMOKE)
			var soot := Color(0.30, 0.27, 0.25)   # a Hullbreaker rocket's cold, sooty second layer
			_check(smoke.size() >= 3 and smoke[0]["smoke"] and float(smoke[0]["life"]) <= 0.35
				and (smoke[0]["col"] as Color).is_equal_approx(soot),
				"rockets emit a short, cold, soot-tinted smoke layer (fallback %s)" % variant[2])
		_advance(fx, float(p["t1"]) + 0.55)
		_check(fx.dstate["proj"].is_empty() and fx.dstate.get("ptrails", []).is_empty(), "%s clears its flight layers" % variant[0])
		fx.free()
	for variant in [["torp", "sunward"], ["htorp", "hullbreakers"], ["startorp", "glasswrights"]]:
		var fx := _fx()
		_volley(fx, "torp", variant[0], variant[1], true)
		var p: Dictionary = fx.dstate["proj"][0]
		_advance(fx, float(p["dead_at"]) + 0.03)
		var point := WEAP._down_point(p)
		# Issue 4212 (RULEBOOK 6.9a): the intercept ring is the baked muzzle hoop born at the kill, never a drawn ring.
		var drawn_ring := fx.rings.any(func(r: Array) -> bool: return r[0].is_equal_approx(point))
		var ring_at := not drawn_ring and _baked_hoop(fx, float(p["down"]), point)
		var flash_at_intercept := fx.flashes.any(func(r: Array) -> bool: return r[0].is_equal_approx(point))
		var star: Node3D = (p["mesh"] as Node3D).get_node_or_null("corona")
		_check(fx.streaks.has(WEAP.BOLT_ENERGY) and ring_at and flash_at_intercept and p.has("down")
			and (star == null or not star.visible), "%s intercept has a layered tracer, counted core and ring before the target" % variant[0])
		fx.free()


# Issue 4212: a visible baked muzzle hoop (book.gd wgas picture) born at or after the given effect time.
func _baked_hoop(fx: RecordFX, since: float, point: Vector3) -> bool:
	for n in fx.find_children("*", "MeshInstance3D", true, false):
		if n.visible and n.global_position.distance_to(point) < 0.01 and str(n.get_meta("pic_key", "")) == "wgas|lw_muzzle_ring":
			var mat := (n as MeshInstance3D).material_override as ShaderMaterial
			if mat != null and float(mat.get_shader_parameter("born")) >= since - 0.001:
				return true
	return false


# Artoo on PR 2461: a round ignites frames after its shot, after other weapons have fired, so it carries its own shared
# force (R493) and the ignition sizes from that, not from whatever was noted last or the fallback.
func _round_weight() -> void:
	var fx := _fx()
	_volley(fx, "torp", "torp", "sunward")
	_volley(fx, "torp", "htorp", "hullbreakers")
	_volley(fx, "battery", "autocannon", "meridian")   # a light gun fires last in the same frame
	var rounds: Array = fx.dstate.get("proj", [])
	_check(rounds.size() >= 2 and float(rounds[0].get("force", -1.0)) == WW.fire("torp")
		and float(rounds[1].get("force", -1.0)) == WW.fire("htorp"), "each round records its own weapon force")
	_check(is_equal_approx(BOOK.size(fx), BOOK.size(fx, {}, WW.fire("autocannon"))), "the frame's noted force is the last weapon fired")
	_advance(fx, fx.now + 0.3)
	var light: float = BOOK.size(fx, {}, WW.fire("autocannon"))
	var torp: float = BOOK.size(fx, {}, float(rounds[0]["force"]))
	var htorp: float = BOOK.size(fx, {}, float(rounds[1]["force"]))
	_check(torp > htorp and htorp > BOOK.size(fx) and BOOK.size(fx) > light,
		"later, a torpedo and a heavy torpedo ignite at their own weights (torpedo > heavy torpedo > fallback > light gun)")


# Artoo on PR 2461: a ram that kills (battle.gd passes the stamped killing contact as "fatal") sizes at the KILL tier,
# bigger than the same ram at the same damage that does not kill; the ram's own force is the explicit heavy RAM_FORCE.
func _ram_kill() -> void:
	var fx := _fx()
	_volley(fx, "torp", "ram", "hullbreakers")
	_check(is_equal_approx(WEAP.noted_force(fx), WEAP.RAM_FORCE), "a ram notes the explicit heavy ram force")
	var hit := {"shield": 0, "hull": 12, "section": "mid", "crit": false}
	var killing := hit.duplicate()
	killing["fatal"] = true
	_check(BOOK.size(fx, killing) > BOOK.size(fx, hit), "a killing ram sizes bigger than the same ram that does not kill")


func _live_wgas(fx: RecordFX, kind: String) -> MeshInstance3D:
	for node in fx.get_children():
		if node is MeshInstance3D and node.visible:
			var pk := String(node.get_meta("pic_key", ""))
			if pk == "wgas|" + kind or pk == "wgas_add|" + kind:
				return node
	return null


func _live_combat(fx: RecordFX, asset_id: String, min_born := -INF, min_life := 0.0) -> MeshInstance3D:
	var best: MeshInstance3D = null
	var best_born := INF
	for node in fx.get_children():
		if node is MeshInstance3D and node.visible and String(node.get_meta("combat_vfx_asset", "")) == asset_id:
			var mat := node.material_override as ShaderMaterial
			if mat != null:
				var born := float(mat.get_shader_parameter("born"))
				var life := float(mat.get_shader_parameter("lifetime"))
				if born >= min_born and life >= min_life and born < best_born:
					best_born = born
					best = node
	return best


func _bound(node: MeshInstance3D, kind: String, unbind := false) -> ShaderMaterial:
	var mat := node.material_override as ShaderMaterial if node != null else null
	_check(mat != null and mat.shader != null and node.mesh != null and node.is_visible_in_tree(), kind + " has a visible shaded quad")
	if mat == null or mat.shader == null:
		return null
	if unbind:
		mat.set_shader_parameter("motion", null)
	_check(mat.shader.get_shader_uniform_list().any(func(u): return str(u["name"]) == "thickness"), kind + " shader compiled")
	for uniform in CHANNELS:
		var expected := BOOK.DIR + "%s/%s_%s.png" % [kind, kind, CHANNELS[uniform]]
		var bound := mat.get_shader_parameter(uniform) as Texture2D
		_check(bound != null and bound.resource_path == expected, kind + " binds " + uniform)
	return mat


func _bound_combat(node: MeshInstance3D, asset_id: String, unbind := false) -> ShaderMaterial:
	var mat := node.material_override as ShaderMaterial if node != null else null
	_check(mat != null and mat.shader != null and node.mesh != null and node.is_visible_in_tree(), asset_id + " has a visible shaded quad")
	if mat == null or mat.shader == null:
		return null
	if unbind:
		mat.set_shader_parameter("motion", null)
	_check(mat.shader.get_shader_uniform_list().any(func(u): return str(u["name"]) == "thickness"), asset_id + " shader compiled")
	for uniform in CHANNELS:
		var expected := COMBAT_VFX.atlas_path(asset_id, CHANNELS[uniform])
		var bound := mat.get_shader_parameter(uniform) as Texture2D
		_check(bound != null and bound.resource_path == expected, asset_id + " binds " + uniform)
	return mat


func _wave_two() -> void:
	var fault := "--wave2-unbound" in OS.get_cmdline_user_args()
	for row in [["torp", "sunward", "lw_trail_exhaust_torp"], ["htorp", "hullbreakers", "lw_trail_exhaust_rockets"],
			["startorp", "glasswrights", "lw_trail_wake_star"]]:
		var fx := _fx(true)
		_volley(fx, "torp", row[0], row[1])
		var shot: Dictionary = fx.dstate["proj"][0]
		var round_node: Node3D = shot["mesh"]
		var tail := round_node.get_node_or_null("fx_weapon_lw_trail_wake_star") as MeshInstance3D
		var ignition: float = shot["t0"]
		var is_star: bool = row[0] == "startorp"
		WEAP.note_force(fx, WW.fire("autocannon"))  # the wake must not read this frame's newer weapon
		_advance(fx, lerpf(float(shot["lt"]), ignition, 0.5))
		_check(_live_wgas(fx, row[2]) == null and _live_combat(fx, "wpn_trail_exhaust_plume") == null and (tail == null or not tail.visible),
			row[0] + " has no wake before ignition")
		_advance(fx, ignition + (0.12 if is_star else 0.32))
		var wake: MeshInstance3D = _live_wgas(fx, row[2]) if is_star else _live_combat(fx, "wpn_trail_exhaust_plume", ignition + 0.20, 0.195)
		if not is_star:
			_check(_live_wgas(fx, row[2]) == null, row[0] + " submits zero duplicate legacy " + row[2] + " alias")
		var wake_mat := _bound(tail, row[2], fault) if is_star else _bound_combat(wake, "wpn_trail_exhaust_plume", fault)
		var pulse: float = shot.get("layer_pulse", 0.0)
		var extent: float = BOOK.size(fx, {}, WW.fire(row[0])) * pulse * fx.unit
		_check(wake_mat != null and is_equal_approx(float(wake_mat.get_shader_parameter("extent")), extent),
			row[0] + " wake uses the carried shot weight and pulse")
		_check(not shot.has("trail") and _sprites(fx, SH.ROCKET_SMOKE).is_empty(), row[0] + " replaces its stock wake")
		if is_star:
			var core := _bound(round_node.get_node_or_null("fx_weapon_lw_body_core_star"), "lw_body_core_star")
			var glints := _bound(round_node.get_node_or_null("fx_weapon_lw_body_glints_star"), "lw_body_glints_star")
			_check(core != null and glints != null and core.shader == glints.shader
				and is_equal_approx(float(core.get_shader_parameter("born")), float(glints.get_shader_parameter("born")))
				and is_equal_approx(float(core.get_shader_parameter("extent")), extent)
				and is_equal_approx(float(glints.get_shader_parameter("extent")), extent), "star body loops in phase at the carried weight")
			var seam: Color = FLOOK.of("glasswrights")["star_seam_glass"]
			_check(core != null and core.get_shader_parameter("seam_glass") == Vector3(seam.r, seam.g, seam.b)
				and float(core.get_shader_parameter("min_pixels")) >= 34.0
				and (core.get_shader_parameter("pic_shape") as Vector2).aspect() < 0.7, "star uses seam-glass and a pointed body with a pixel floor")
			_check(tail != null and wake == null and wake_mat != null
				and is_equal_approx(float(wake_mat.get_shader_parameter("born")), ignition), "star uses the attached wake from ignition")
			var before := round_node.global_position
			_advance(fx, fx.now + 0.05)
			_check(tail != null and tail.is_visible_in_tree() and not round_node.global_position.is_equal_approx(before)
				and tail.global_position.is_equal_approx(round_node.global_position), "star wake follows the round instead of leaving floating samples")
			_bound(_live_wgas(fx, "lw_muzzle_release_star"), "lw_muzzle_release_star")
		else:
			_check(round_node.has_meta("kit"), row[0] + " retains its authored casing")
		if wake != null:
			var origin := wake.global_position
			_advance(fx, fx.now + 0.05)
			_check(wake.visible and wake.global_position.is_equal_approx(origin), row[0] + " wake stays detached")
		_advance(fx, float(shot["t1"]) + 0.15)
		if is_star:
			_bound(_live_wgas(fx, "lw_impact_fracture_star"), "lw_impact_fracture_star")
		_advance(fx, float(shot["t1"]) + 0.65)
		_check(fx.dstate["proj"].is_empty() and _live_wgas(fx, row[2]) == null and _live_combat(fx, "wpn_trail_exhaust_plume") == null
			and (tail == null or not tail.is_visible_in_tree()), row[0] + " retires its flight layers")
		fx.free()
	var fx := _fx(true)
	WEAP.note_force(fx, WW.fire("startorp"))
	WEAP._impact(fx, "star", 3, null, {"p": Vector3.ZERO, "n": Vector3.LEFT, "shield": true}, fx.now,
		Color.WHITE, Vector3.RIGHT, {"hull": 0.0, "shield": 20.0}, 1.0, 0.0)
	_bound(_live_wgas(fx, "lw_shield_arc_star"), "lw_shield_arc_star")
	fx.free()


func _star_impact(capped: bool) -> void:
	var fx := _fx()
	var t: float = fx.now
	WEAP._big_hit(fx, null, {"p": Vector3.ZERO, "n": Vector3.LEFT}, t, 1.0, FLOOK.weapon("glasswrights"), true, "star", true)
	_advance(fx, t + 1.0 / 30.0)
	var flash := fx.get_node_or_null("fx_staged_flash") as MeshInstance3D
	var mat := flash.material_override as ShaderMaterial if flash != null else null
	_check(mat != null and mat.get_shader_parameter("impact_star") == capped, "star's staged flash uses the cap only on the layered path")
	if capped:
		var body := fx.get_node_or_null("fx_staged_body") as MeshInstance3D
		var body_mat := body.material_override as ShaderMaterial if body != null else null
		_check(body_mat != null and body_mat.get_shader_parameter("impact_star") == true
			and float(body_mat.get_shader_parameter("lifetime")) < 0.16, "star's metal-hit body uses the capped, short bake")
		_check(_sprites(fx, 24).is_empty(), "star doesn't stack a white pinpoint over its capped flash") # flash.gd's SPR_DEATH_CORE
	fx.free()


func _ordnance_impact_ladder() -> void:
	var widths: Array[float] = []
	for look in ["rockets", "torp", "star"]:
		var fx := _fx()
		var at: float = fx.now
		var star: bool = look == "star"
		var force := 18.0
		var damage := {"hull": 30.0}
		WEAP.note_force(fx, force)
		WEAP._big_hit(fx, null, {"p": Vector3.ZERO, "n": Vector3.LEFT}, at, 1.0, FLOOK.weapon("glasswrights"),
			star, look, true, damage)
		_advance(fx, at + 1.0 / 30.0)
		var flash_kind: String = PILOT.event(PILOT.HIT)["maps"]["flash"]["kind"]
		var flash := fx.get_node_or_null("fx_staged_flash" if star else flash_kind) as MeshInstance3D
		var mat := flash.material_override as ShaderMaterial if flash != null else null
		var pixels := float(mat.get_shader_parameter("min_pixels")) if mat != null else 0.0
		widths.append(pixels)
		_check(pixels > 0.0 and pixels <= 38.0 * BOOK.size(fx, damage, force),
			look + " uses a capped contact footprint on the shared force curve")
		fx.free()
	_check(widths[0] < widths[1] and widths[1] < widths[2], "rocket < torpedo < star hull flash widths: %s" % [widths])


# Issue 3123 / 3130: with nothing set the game draws the weapon layers (R485); "off" is the control arm.
func _switch_default() -> void:
	var cases := [["", LAYERS.DEFAULT], ["off", []], ["none", []], ["weapons", LAYERS.DEFAULT],
		["weapons,sparks", ["sparks"] + LAYERS.DEFAULT], ["all", LAYERS.LAYERS.filter(func(l): return l != "scorch")], ["all,scorch", LAYERS.LAYERS], ["muzzle,impact", ["muzzle", "impact"]]]
	for c in cases:
		OS.set_environment("VS_LAYER_SPLIT", c[0])
		LAYERS.reset()
		var got: Array = LAYERS.resolved()
		_check(got == c[1], "VS_LAYER_SPLIT=%s resolves to %s (got %s)" % [c[0] if c[0] != "" else "<unset>", c[1], got])
	var opt_in := ["flash", "core", "debris", "smoke", "sparks", "scorch"]
	_check(opt_in.all(func(l): return not LAYERS.DEFAULT.has(l)), "the 2419 death and hit layers (scorch too) stay opt-in")
	OS.set_environment("VS_LAYER_SPLIT", "")
	LAYERS.reset()
	_check(not LAYERS.on("scorch") and LAYERS.mod("scorch") == null, "unset leaves the scorch layer off and unloaded")


func _run() -> void:
	var old := OS.get_environment("VS_LAYER_SPLIT")
	_switch_default()
	OS.set_environment("VS_LAYER_SPLIT", "off")
	LAYERS.reset()
	_bolts()
	_plasma_palette()
	_muzzles()
	_muzzle_budget()
	_ordnance()
	_round_weight()
	_ram_kill()
	_star_impact(false)
	OS.set_environment("VS_LAYER_SPLIT", "all")
	LAYERS.reset()
	_wave_two()
	_star_impact(true)
	_ordnance_impact_ladder()
	OS.set_environment("VS_LAYER_SPLIT", "")
	LAYERS.reset()
	_wave_two()
	_star_impact(true)
	OS.set_environment("VS_LAYER_SPLIT", old)
	LAYERS.reset()
	print("PASS shared weapon layers" if failures == 0 else "FAIL shared weapon layers: %d" % failures)
	quit(0 if failures == 0 else 1)
