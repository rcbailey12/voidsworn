extends SceneTree

const API := preload("res://rules/battle_api.gd")
const FX := preload("res://fx/fx.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const SFX := preload("res://audio/sfx.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const SH := preload("res://fx/fx_shaders.gd")
const CORE := preload("res://fx/layers/core.gd")
const BREACH := preload("res://fx/fx_breach.gd")

var failures := 0
var fx: FX
var sounds: Array[String] = []
var sizzles: Array[Dictionary] = []


func _init() -> void:
	GUARD.arm(self, "status_fx_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)
	else:
		print("PASS ", message)


func _run() -> void:
	var api := API.new()
	check(api.load_rules() == "", "rules load")
	api.new_battle_scenario("s1", 1693)
	var target: Dictionary = api.R.alive("player")[0]
	var attacker: Dictionary = api.R.alive("enemy")[0]
	var world := Node3D.new()
	root.add_child(world)
	var camera := Camera3D.new()
	world.add_child(camera)
	camera.position = Vector3(0, 4, 18)
	var sfx := SFX.new()
	world.add_child(sfx)
	sfx.cue_started.connect(func(cue: String, opts: Dictionary) -> void:
		sounds.append(cue)
		if cue == "acid_sizzle":
			sizzles.append(opts))
	fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "low", "sfx": sfx, "camera": camera, "shake": 0.0})
	var primitive := BoxMesh.new()
	primitive.size = Vector3(18, 4, 7)
	primitive.subdivide_width = 17
	primitive.subdivide_depth = 5
	var box := ArrayMesh.new()
	box.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, primitive.get_mesh_arrays())
	for unit in [target, attacker]:
		var body := Node3D.new()
		world.add_child(body)
		var mesh := MeshInstance3D.new()
		mesh.mesh = box
		body.add_child(mesh)
		if unit.id == attacker.id: body.position = Vector3(-32, 4, 1)
		fx.add_ship(unit.id, body, {"faction": "eclipse" if unit.id == attacker.id else "meridian",
			"meshes": [mesh], "shielded": unit.id == target.id})
	var s: SHIP = fx.ship(target.id)
	target.st.acid = 2
	target.regenLock = 1
	target.shp = float(target.shMax) * 0.5
	api.R.syncShields(target)
	var u: Dictionary = api.view().units.filter(func(v): return v.id == target.id)[0]
	var empty := u.duplicate()
	empty["shp"] = 0.0
	empty["sh"] = [0, 0, 0, 0]
	var inactive := u.merged({"st": {"acid": 0}}, true)
	# An in-flight shot can delay mist until after the status has already expired.
	s.busy_until = fx.now + 1.0
	fx.sync_ship(s.id, u)
	fx.step(0.05)
	check(s._acid_mist == null and s._acid_next > fx.now, "an in-flight shot delays the first acid puff")
	fx.sync_ship(s.id, inactive)
	fx.step(0.05)
	check(s._acid_next == 0.0 and s._acid_fallback_start < 0.0 and s._acid_fallback.is_empty() and s._sizzle_count == 0 and s._sizzle_next == 0.0,
		"acid expiry resets the episode even when no mist spawned")
	s.busy_until = fx.now
	# Start with a restored view, then let an actual bio hull hit supply a new local source.
	fx.sync_ship(s.id, u)
	fx.step(0.05)
	check(s._acid_mist != null and s._acid_mist.emitted == 2 and not s._acid_fallback.is_empty(),
		"an idle restored metal ship emits two acid puffs from real plating without a recorded impact")
	check((s._acid_fallback.get("n", Vector3.ZERO) as Vector3).dot(Vector3.BACK) > 0.9,
		"restored mist starts on the plating facing the camera")
	check(sizzles.size() == 1 and float(sizzles[0].get("gain", 1.0)) <= 0.25, "the first acid sizzle is attenuated")
	check(s._shield_mi.visible and (s._shield_mat.get_shader_parameter("ion_arc") as Vector2).x >= 0.0,
		"the battle view starts a shield arc on the idle ion-locked ship at half shields")
	var partial := u.duplicate()
	partial.erase("shp")
	partial.erase("shMax")
	fx.sync_ship(s.id, partial)
	fx.step(0.05)
	check(s._shield_fraction == 0.5 and (s._shield_mat.get_shader_parameter("ion_arc") as Vector2).x >= 0.0,
		"a partial sync keeps the last known shield fraction and the ion arc")
	var pulse_end := s._ion_until
	fx.sync_ship(s.id, u)
	fx.step(pulse_end - fx.now + 0.01)
	check(not s._shield_mi.visible, "the locked shield goes dark between flickers across repeated syncs")
	fx.step(s._ion_next - fx.now + 0.01)
	check(s._shield_mi.visible and s._ion_until > pulse_end, "the lock produces another idle arc")
	fx.sync_ship(s.id, empty)
	fx.step(0.05)
	check(not s._shield_mi.visible and (s._shield_mat.get_shader_parameter("ion_arc") as Vector2).x < 0.0,
		"draining a shield clears an arc already in progress")
	for i in 8:
		fx.sync_ship(s.id, empty)
		fx.step(0.25)
		if s._shield_mi.visible:
			break
	check(not s._shield_mi.visible, "the empty shield stays dark across repeated ion lock syncs")
	fx.sync_ship(s.id, u)
	fx.step(0.05)
	check((s._shield_mat.get_shader_parameter("ion_arc") as Vector2).x >= 0.0, "an ion lock can flicker again once shields return")
	s.shield_break(fx, 0)
	fx.step(0.05)
	check(s._shield_mi.visible and (s._shield_mat.get_shader_parameter("ion_arc") as Vector2).x < 0.0,
		"a shield break clears the ion arc before the next sync while the collapse still plays")
	var first_hit := fx.volley(attacker.id, "bio", s.id, {"weapon_id": "bioplasma", "shots": [true], "hits": [{"shield": 0, "hull": 2}]})
	if first_hit.impacts.size() == 1:
		fx.step(float(first_hit.impacts[0]) + 0.05)
	var spots: Array = s.get_meta("acid_spots", [])
	check(not spots.is_empty(), "a bio volley supplies a recorded hull impact")
	if not spots.is_empty():
		s.root.position += Vector3(13, 0, 5)
		# Start a fresh acid episode on the moved hull. The mixer spaces cues on the wall clock.
		fx.sync_ship(s.id, empty.merged({"st": {"acid": 0}}, true))
		fx.step(0.05)
		sizzles.clear()
		sfx.last.erase("acid_sizzle")
		fx.sync_ship(s.id, empty)
		fx.step(0.05)
		check(sizzles.size() == 1 and sizzles[0].get("pos") == s.to_world(spots.back()[0]),
			"the sizzle rearms and follows the recorded spot on a moved hull")
	var settled_count := 0
	for i in 40:
		sfx.last.erase("acid_sizzle")
		fx.sync_ship(s.id, empty)
		fx.step(0.30)
		if i == 6 and s._acid_mist != null:
			settled_count = s._acid_mist.emitted
	check(sizzles.size() == 2 and float(sizzles[1].get("gain", 1.0)) < float(sizzles[0].get("gain", 1.0)),
		"a long acid episode plays just two sizzles, with the second quieter")
	check(s._acid_mist != null and settled_count > 2 and s._acid_mist.emitted == settled_count
		and s._acid_mist.mi.get_parent() == s._dmg_root,
		"the attached mist settles by two seconds even if acid stays active across syncs")
	var next_hit := fx.volley(attacker.id, "bio", s.id, {"weapon_id": "bioplasma", "shots": [true], "hits": [{"shield": 0, "hull": 2}]})
	if next_hit.impacts.size() == 1:
		fx.step(float(next_hit.impacts[0]) + 0.05)
		fx.step(0.30)
	check(s._acid_mist != null and s._acid_mist.emitted > settled_count and sizzles.size() == 2,
		"another hull hit renews the mist without rearming the sizzles")
	fx.sync_ship(s.id, {"st": {"acid": 0}, "regenLock": false})
	fx.step(0.05)
	check(s._acid_mist == null and not s._shield_mi.visible, "both effects stop when their status expires")

	# Each impact sees its actual remaining pool, even when routing and a later shot change it again.
	target.shp = 30.0
	target.shMax = 100.0
	target.route = [0, 0, 0, 0]
	api.R.syncShields(target)
	api.take_events()
	var hits: Array = []
	for damage in [5.0, 2.0]:
		api.R.applyHit(attacker, {"crit": 0, "pierce": 0}, target, damage, 0)
		hits.append_array(api.take_events().filter(func(e): return e.t == "hit"))
	check(hits.size() == 2 and hits[0].get("shieldFraction") == 0.25 and hits[1].get("shieldFraction") == target.shp / target.shMax,
		"the first hit leaves exactly 25 percent and the second reports its routed pool")
	fx.volley(attacker.id, "battery", s.id, {"shots": [true, true], "hits": hits})
	check(not sounds.has("shield_sputter"), "the sputter waits for the hit")
	for i in 80: fx.step(0.05)
	var strained := 0
	for w in s._hitw:
		if w.w > 0.0: strained += 1
	check(strained == 1, "only the below-quarter hit books a strained ripple")
	check(sounds.count("shield_sputter") == 1, "one sputter plays for the strained hit")
	s.shield_hit(fx, Vector3.RIGHT, fx.now, 1.0, 5.0, 0.5, 0.0)
	check(s._hitw[s._hit_i].w == 0.0, "an empty pool leaves the collapse unstrained")
	_check_burn_state(world, box)
	_check_bio_palettes(fx.ship(attacker.id), s, world, box)
	_check_contact_mist_window(_add_test_hull("mist_target", "hullbreakers", Vector3(8, 4, -14), world, box))
	_check_armor_share(api, attacker, target)
	world.free()
	print("status_fx_check: %d failures" % failures)
	quit(1 if failures else 0)


func _check_armor_share(api: API, attacker: Dictionary, target: Dictionary) -> void:
	attacker.crit = -100.0
	target.armor = 0.5
	target.braced = true
	target.shp = 0.0
	api.R.syncShields(target)
	for case in [[0, 0.0, 0.5, 6.0], [2, 0.0, 0.25, 9.0], [0, 0.5, 0.25, 9.0]]:
		api.take_events()
		var result: Dictionary = api.R.applyHit(attacker, {"armorPierce": case[1]}, target, 20.0, case[0])
		var hits := api.take_events().filter(func(e): return e.t == "hit")
		check(hits.size() == 1 and hits[0].get("armorFraction") == case[2] and result.hull == case[3],
			"armour share matches plate mitigation apart from brace (quad %d, armour pierce %.1f)" % [case[0], case[1]])
		check(hits.size() == 1 and hits[0].get("hit_stamp", -1) == result.combat_event.timestamp,
			"the same armoured hit carries the combat record stamp")
	target.shp = target.shMax
	api.R.syncShields(target)
	api.R.applyHit(attacker, {}, target, 2.0, 0)
	var screened := api.take_events().filter(func(e): return e.t == "hit")
	check(screened.size() == 1 and screened[0].get("armorFraction") == 0.0 and screened[0].hull == 0.0,
		"a fully shielded shot reports no plate mitigation")


func _add_test_hull(id: String, faction: String, at: Vector3, world: Node3D, box: Mesh) -> SHIP:
	var body := Node3D.new()
	world.add_child(body)
	body.position = at
	var mesh := MeshInstance3D.new()
	mesh.mesh = box
	body.add_child(mesh)
	fx.add_ship(id, body, {"faction": faction, "meshes": [mesh]})
	return fx.ship(id)


func _check_bio_palettes(eclipse: SHIP, control: SHIP, world: Node3D, box: Mesh) -> void:
	_add_test_hull("chorus", "chorus", Vector3(-70, 4, 1), world, box)
	var targets: Array[SHIP] = [eclipse, control]
	for faction in ["chorus", "sunward", "hullbreakers", "glasswrights"]:
		targets.append(_add_test_hull(faction + "_target", faction, Vector3(8, 4, targets.size() * 14), world, box))
	fx.quality = "max" # Low skips the impact fume.
	var violet: Color = eclipse.fac.damage_glow
	var green: Color = fx.faction_info("chorus").weapon
	check(eclipse.acid_colour() == violet and violet.b > maxf(violet.r, violet.g), "Eclipse idle and tick acid use its violet damage glow")
	check(FX.SpriteKind.BIO_CONTACT_GLOB == 29 and FX.SMOKY.has(FX.SpriteKind.BIO_CONTACT_GLOB), "the bio contact glob is registry kind 29 (fx.SpriteKind) in the smoke pool")
	for ship in targets:
		var expected := ship.acid_colour()
		var flash: Color = expected.lerp(Color.WHITE, 0.60) if ship == eclipse else expected
		var allow_vapour: bool = ship.faction not in ["glasswrights", "chorus"]
		var flash_rgb := Vector3(flash.r, flash.g, flash.b)
		if ship != eclipse:
			var no_lime := expected.g < 0.14 and expected.r < 0.14 and expected.b < 0.14
			var local_colour := expected.g > expected.r if ship.faction == "chorus" else expected.g <= expected.r
			check(no_lime and local_colour, "only Chorus uses dark bile on contact, checked on " + ship.faction)
		var smoke: POOLS.Pool = fx.pools["smk"]
		var streaks: POOLS.Pool = fx.pools["stk"]
		smoke.flush()
		fx.pools["spr"].flush()
		streaks.flush()
		fx.spr_kinds = {}
		var volley := fx.volley("chorus", "bio", ship.id, {"weapon_id": "bioplasma", "shots": [true], "hits": [{"shield": 0, "hull": 2}]})
		if volley.impacts.size() != 1:
			check(false, "Chorus volley hits " + ship.faction)
			continue
		var impact_at: float = fx.now + float(volley.impacts[0])
		# Play the impact and its first fume beat without flushing the payloads under test.
		fx.now = impact_at + 0.10
		fx._run_later()
		var contact := Vector3(expected.r, expected.g, expected.b)
		var drops := 0
		var fumes := 0
		var glob_ok := false
		var colours_ok := true
		var short_lived := true
		var dim := true
		for offset in range(0, smoke.pending.size(), POOLS.STRIDE * smoke.vpp):
			# Read the submitted vertices, one per sprite. The flight glob precedes the impact.
			var rgb := Vector3(smoke.pending[offset + 12], smoke.pending[offset + 13], smoke.pending[offset + 14])
			var kind := int(smoke.pending[offset + 18])
			if smoke.pending[offset + 7] < impact_at - 0.0001:
				if kind == 15:
					glob_ok = _same_hue(rgb, Vector3(green.r, green.g, green.b))
				continue
			if kind == 20:
				fumes += 1
				dim = dim and smoke.pending[offset + 15] < 0.25
			elif kind == FX.SpriteKind.BIO_CONTACT_GLOB:
				drops += 1
				dim = dim and smoke.pending[offset + 15] < 1.0 and maxf(maxf(rgb.x, rgb.y), rgb.z) <= 0.25
			else:
				colours_ok = false
			colours_ok = colours_ok and _same_hue(rgb, contact)
			short_lived = short_lived and smoke.pending[offset + 7] + smoke.pending[offset + 11] <= impact_at + 2.0
		# Main's Build B (PR 2133) draws the flight glob as the BOLT_BIO sprite in the bright pool.
		var bright: POOLS.Pool = fx.pools["spr"]
		for offset in range(0, bright.pending.size(), POOLS.STRIDE * bright.vpp):
			if bright.pending[offset + 7] < impact_at - 0.0001 and int(bright.pending[offset + 18]) == FX.SpriteKind.BOLT_BIO:
				var flight := Vector3(bright.pending[offset + 12], bright.pending[offset + 13], bright.pending[offset + 14])
				glob_ok = glob_ok or _same_hue(flight, Vector3(green.r, green.g, green.b))
		check(glob_ok, "Chorus retains its green flight glob toward " + ship.faction)
		check(drops == 8 and (fumes > 0 if allow_vapour else fumes == 0) and colours_ok,
			"bioplasma droplets keep the contact palette and only allowed hulls carry fume on " + ship.faction)
		check(dim and short_lived, "contact droplets and fume are dim and gone within two seconds on " + ship.faction)
		var contact_streaks := 0
		for offset in range(0, streaks.pending.size(), POOLS.STRIDE * streaks.vpp):
			if streaks.pending[offset + 7] >= impact_at - 0.0001:
				contact_streaks += 1
		check(not fx.spr_kinds.has(19) and contact_streaks == 0, "bioplasma contact emits no warm vent sparks on " + ship.faction)
		var light: Color = fx._lev.back()[4]
		check(_same_hue(Vector3(light.r, light.g, light.b), flash_rgb), "bioplasma impact light uses the hull's flash palette on " + ship.faction)
		fx.step(0.16)
		var heat_pools: Dictionary = fx.dstate.get("heat_pools", {})
		check(not heat_pools.has(ship.id) and not fx.spr_kinds.has(21), "bioplasma leaves no orange heat spot on " + ship.faction)
		ship.flush_damage(fx)
		var mark_colour: Variant = null
		for node in ship._hole_nodes:
			var mat: ShaderMaterial = node.material_override
			if mat.get_shader_parameter("weapon") is Vector3:
				mark_colour = mat.get_shader_parameter("acid_tint")
		check(mark_colour is Vector3 and _same_hue(mark_colour, contact),
			"the etched acid mark has the struck hull's palette on " + ship.faction)
		# The gland's muzzle flash (main's shared muzzle kit) is also an fx_weapon_flash: read the one born at contact.
		var splash: MeshInstance3D = null
		for node in fx.get_children():
			if node is MeshInstance3D and str(node.name).begins_with("fx_weapon_flash") and node.material_override is ShaderMaterial \
					and absf(float(node.material_override.get_shader_parameter("born")) - impact_at) < 0.001:
				splash = node
		check(splash != null and _same_hue(splash.material_override.get_shader_parameter("weapon_tint"), flash_rgb),
			"bioplasma splash uses the hull's flash palette on " + ship.faction)
		var puffs := 0
		var puff_colour := true
		var cooling_cards := 0
		for node in fx.get_children():
			var is_cool := str(node.name).contains("fx_weapon_cool")
			var is_vent := str(node.name).contains("fx_weapon_vent")
			if (is_cool or is_vent) and node is MeshInstance3D and node.material_override is ShaderMaterial:
				var mat: ShaderMaterial = node.material_override
				var born := float(mat.get_shader_parameter("born"))
				if is_cool and absf(born - impact_at - 0.12) < 0.001:
					cooling_cards += 1
				if is_vent and born >= impact_at - 0.001 and born <= impact_at + 0.021:
					puffs += 1
					puff_colour = puff_colour and _same_hue(mat.get_shader_parameter("weapon_tint"), contact)
		check(puffs > 0 and puff_colour if allow_vapour else puffs == 0,
			"bioplasma pressure puff keeps the contact palette or stays absent on " + ship.faction)
		check(cooling_cards == (1 if allow_vapour else 0),
			"bioplasma cooling gas cards on %s: %d, expected %d" % [ship.faction, cooling_cards, int(allow_vapour)])
		if ship == eclipse:
			check(not eclipse._marks.is_empty() and eclipse._marks.back().wound_kind == 3,
				"the lingering bioplasma scar uses the Eclipse wound kind")
		_check_mist_submission(ship, contact)
		_check_bio_crit(ship)


func _check_bio_crit(ship: SHIP) -> void:
	var streaks: POOLS.Pool = fx.pools["stk"]
	streaks.flush()
	fx.spr_kinds = {}
	var plates_before: int = fx.pools["plate"].emitted
	var volley := fx.volley("chorus", "bio", ship.id, {"weapon_id": "bioplasma", "shots": [true],
		"hits": [{"shield": 0, "hull": 2, "crit": true}]})
	if volley.impacts.size() != 1:
		check(false, "critical Chorus volley hits " + ship.faction)
		return
	var impact_at: float = fx.now + float(volley.impacts[0])
	fx.now = impact_at
	fx._run_later()
	var contact_streaks := 0
	for offset in range(0, streaks.pending.size(), POOLS.STRIDE * streaks.vpp):
		if streaks.pending[offset + 7] >= impact_at - 0.0001:
			contact_streaks += 1
	check(not fx.spr_kinds.has(19) and contact_streaks == 0 and fx.pools["plate"].emitted == plates_before,
		"critical bio hits do not add generic impact sparks or fragments on " + ship.faction)
	fx.step(0.15)


func _check_contact_mist_window(ship: SHIP) -> void:
	var stale := [Vector3.LEFT * 5.0, fx.now - 3.0, Vector3.UP]
	ship.set_meta("acid_spots", [stale])
	fx.sync_ship(ship.id, {"st": {"acid": 1}})
	fx.step(0.05)
	check(ship._acid_mist == null, "a late status sync does not restart mist on a three-second-old mark")
	var fresh_at: float = fx.now - 0.8
	ship.set_meta("acid_spots", [stale, [Vector3.RIGHT * 5.0, fresh_at, Vector3.UP]])
	ship._emit_acid(fx)
	ship._emit_acid(fx)
	var mist := ship._acid_mist
	var local_and_short := mist != null and mist.n_pending == 4
	if mist != null:
		for offset in range(0, mist.pending.size(), POOLS.STRIDE * mist.vpp):
			local_and_short = local_and_short and mist.pending[offset + 4] > 0.0
			local_and_short = local_and_short and mist.pending[offset + 7] + mist.pending[offset + 11] <= fresh_at + 2.0001
		mist.flush()
	check(local_and_short, "a new hit renews mist only on the fresh mark and only until two seconds from contact")


func _check_mist_submission(ship: SHIP, expected: Vector3) -> void:
	# Emit through the status path and inspect the submitted particles before the frame flush.
	ship._emit_acid(fx)
	var mist := ship._acid_mist
	if ship.faction in ["glasswrights", "chorus"]:
		check(mist == null, "no acid status vapour on " + ship.faction)
		return
	var eclipse: bool = ship.faction == "eclipse"
	var expected_count := 1 if eclipse else 2
	check(mist != null and mist.n_pending == expected_count, "status mist produces its local puffs on " + ship.faction)
	if mist == null: return
	var ok := true
	for offset in range(0, mist.pending.size(), POOLS.STRIDE * mist.vpp):
		var rgb := Vector3(mist.pending[offset + 12], mist.pending[offset + 13], mist.pending[offset + 14])
		ok = ok and _same_hue(rgb, expected) and mist.pending[offset + 7] + mist.pending[offset + 11] <= fx.now + 2.0
		if not eclipse:
			ok = ok and int(mist.pending[offset + 18]) == 7 and mist.pending[offset + 15] < 0.18
	check(ok, "status mist uses the local palette and a short fade, with no non-Eclipse emission on " + ship.faction)
	mist.flush()


func _same_hue(rgb: Vector3, expected: Vector3) -> bool:
	# Volley power can scale all three channels together.
	return rgb.normalized().is_equal_approx(expected.normalized())


func _check_burn_state(world: Node3D, box: Mesh) -> void:
	check(CORE.warm_mats(fx).any(func(m: Material) -> bool: return m is ShaderMaterial and m.get_meta("burn_state_warm", false) == true and CORE.is_core_mat(m)), "core warms burn_state quad material")
	var shapes := {}; var facs := ["sunward", "hullbreakers", "meridian", "chorus", "glasswrights", "eclipse"]; var mid3 := {"eng": {"hp": 100.0, "max": 100.0}, "mid": {"hp": 30.0, "max": 100.0}, "prow": {"hp": 100.0, "max": 100.0}}
	for fi in facs.size():
		var fac := str(facs[fi]); var sh := _add_test_hull("burn_" + fac, fac, Vector3(40.0 + float(fi) * 22.0, 4.0, -30.0), world, box); var fl0 := fx.flash_log.size()
		fx.sync_ship(sh.id, {"hp": 25.0, "maxHp": 100.0, "burning": true, "sec": mid3, "st": {"fire": 0}}); check(not sh._burn.shown(), fac + ": raw boss flag with fire=0 stays dark")
		fx.sync_ship(sh.id, {"hp": 25.0, "maxHp": 100.0, "burning": false, "sec": mid3, "st": {"acid": 2}}); fx.step(0.35); check(not sh._burn.shown() and (sh._acid_mist != null if sh.acid_vapour_allowed() else sh._acid_mist == null), fac + ": acid-only stays dark for fire")
		var rng0 := int(fx.rng.state); fx.sync_ship(sh.id, {"hp": 25.0, "maxHp": 100.0, "burning": true, "sec": mid3, "st": {"acid": 0}}); fx.step(0.05)
		var mat: ShaderMaterial = sh._burn._mat; var atlas: Texture2D = mat.get_shader_parameter("atlas") as Texture2D if mat != null else null
		check(sh._burn.shown() and mat != null and not CORE.is_core_mat(mat) and atlas != null and atlas.resource_path.ends_with("damage_vent_color.png") and mat.get_shader_parameter("heat_atlas") == null and int(fx.rng.state) == rng0 and fx.flash_log.size() == fl0, fac + ": rooted burn wisp uses shared vent color only with zero RNG or flash")
		if mat != null: shapes[str(mat.get_shader_parameter("shape"))] = true
		if fac in ["sunward", "chorus", "eclipse"]:
			fx.sync_ship(sh.id, {"hp": 25.0, "maxHp": 100.0, "sec": mid3, "st": {"acid": 2}}); fx.step(0.35); check(sh._burn.shown() and (sh._acid_mist != null if fac != "chorus" else sh._acid_mist == null), fac + ": partial acid sync preserves fire and coexists")
			fx.sync_ship(sh.id, {"hp": 25.0, "maxHp": 100.0, "burning": false, "sec": mid3, "st": {"acid": 2}}); fx.step(0.05); check(not sh._burn.shown() and (sh._acid_mist != null if fac != "chorus" else sh._acid_mist == null) and fx.flash_log.size() == fl0 and (not sh._damage_emitters.is_empty() if fac == "sunward" else true), fac + ": clearing fire keeps acid and wound intact")
			fx.sync_ship(sh.id, {"hp": 25.0, "maxHp": 100.0, "burning": true, "sec": mid3, "st": {"acid": 0}}); fx.step(0.05)
	check(shapes.size() == 6, "all six canonical factions use distinct wisp silhouettes")
	var sun: SHIP = fx.ship("burn_sunward"); var a0 := float(sun._burn._mat.get_shader_parameter("anim_t")); var b0 := float(sun._burn._mat.get_shader_parameter("born"))
	fx.step(0.10); var a1 := float(sun._burn._mat.get_shader_parameter("anim_t")); fx.reduce_motion = true; fx.step(0.10); var a2 := float(sun._burn._mat.get_shader_parameter("anim_t"))
	check(a1 > a0 and is_equal_approx(a2, a1) and float(sun._burn._mat.get_shader_parameter("calm_u")) == 0.0 and is_equal_approx(float(sun._burn._mat.get_shader_parameter("born")), b0), "Reduce Motion freezes motion at full light without restart")
	fx.reduce_motion = false; fx.reduce_flashing = true; fx.step(0.10); var a3 := float(sun._burn._mat.get_shader_parameter("anim_t"))
	check(is_equal_approx(a3, a2) and float(sun._burn._mat.get_shader_parameter("calm_u")) == 1.0 and is_equal_approx(float(sun._burn._mat.get_shader_parameter("born")), b0), "Reduce Flashing freezes motion at 60 percent light")
	fx.reduce_flashing = false; fx.step(0.10); check(float(sun._burn._mat.get_shader_parameter("anim_t")) > a3 and float(sun._burn._mat.get_shader_parameter("calm_u")) == 0.0, "comfort off resumes motion cleanly")
	var old_p: Vector3 = sun._burn._site["p"]; var cut: BREACH.Ent = BREACH.hole(sun.hull, old_p, Vector3.UP, sun.hull.L * 0.08, 1.0, 0.14, 1.0); cut.sec = 1; sun._ents[1].append(cut); sun.damage_revision += 1; fx.step(0.05)
	check(sun._burn.shown() and (sun._burn._site["p"] as Vector3).distance_to(old_p) >= cut.R * 1.15 and (sun._burn._site["n"] as Vector3).y >= 0.35, "hull cut re-anchors burn wisp off open mouth onto upper plating")
	var cap0: float = fx.cap_k; fx.cap_k = 0.5; sun.weight = 1; sun.set_stages(fx, [3, 3, 0]); fx.step(0.05); check(not sun._burn.shown() and sun.damage_counts().fire == 2 and sun._burning, "full fire cap hides burn wisp without evicting wounds or quenching")
	sun.set_stages(fx, [0, 3, 0]); fx.step(0.10); check(not sun._burn.shown() and sun.damage_counts().fire == 2, "fading fire slot still counts against burn wisp cap")
	fx.step(0.80); check(sun._burn.shown() and sun.damage_counts().fire == 2, "burn wisp retries once fading fire slot frees")
	fx.cap_k = cap0; fx.compat = true; fx.step(0.05); check(sun._burn.shown(), "burn wisp stays visible under Compatibility")
	fx.compat = false; sun.root.visible = false; fx.step(0.05); check(not sun._burn.shown(), "hidden ship hides burn wisp")
	sun.root.visible = true; sun.squadron = true; fx.step(0.05); check(not sun._burn.shown(), "squadron exclusion hides burn wisp")
	sun.squadron = false; fx.sync_ship(sun.id, {"hp": 25.0, "maxHp": 100.0, "burning": false, "sec": mid3}); sun.busy_until = fx.now + 0.4
	fx.sync_ship(sun.id, {"hp": 25.0, "maxHp": 100.0, "burning": true, "sec": mid3}); fx.step(0.05); check(not sun._burn.shown(), "busy_until holds fire onset until shot settles")
	fx.step(0.45); check(sun._burn.shown(), "burn wisp applies once busy_until settles")
	sun.flush_damage(fx); sun.hull.tm = null; sun.damage_revision += 1; fx.step(0.05); check(not sun._burn.shown() and sun._burn.misses > 0 and sun._burning, "missing surface records miss without quenching")
	var load_ids: Array[String] = []
	for i in 20:
		var bid := "burn_load_%d" % i; load_ids.append(bid); var _bs := _add_test_hull(bid, str(facs[i % 6]), Vector3(-40.0 - float(i) * 20.0, 4.0, -60.0), world, box); fx.sync_ship(bid, {"burning": true, "hp": 25.0, "maxHp": 100.0})
	fx.step(0.05); check(load_ids.all(func(bid: String) -> bool: var bs: SHIP = fx.ship(bid); return bs._burn.shown() and bs.damage_counts().fire <= bs.damage_caps(fx.cap_k).x), "20 burning hulls stay within fire caps")
	var reuse_root: Node3D = fx.ship("burn_eclipse").root; fx.sync_ship("burn_eclipse", {"fled": true}); check(not fx.ship("burn_eclipse")._burn.shown(), "flee retires burn wisp")
	fx.remove_ship("burn_eclipse"); fx.add_ship("burn_eclipse", reuse_root, {"faction": "eclipse", "meshes": [reuse_root.get_child(0)]}); check(not fx.ship("burn_eclipse")._burn.shown() and not fx.ship("burn_eclipse")._burning, "ID reuse starts clear of stale burn state")
	for bid in load_ids + ["burn_sunward", "burn_hullbreakers", "burn_meridian", "burn_chorus", "burn_glasswrights", "burn_eclipse"]:
		var dead_s: SHIP = fx.ship(bid); fx.remove_ship(bid)
		if dead_s != null and is_instance_valid(dead_s.root): dead_s.root.queue_free()
