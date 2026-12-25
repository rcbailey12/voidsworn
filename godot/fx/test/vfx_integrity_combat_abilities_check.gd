extends SceneTree

# Issue 4197 (Refs 4154, 3978; RULEBOOK 6.7 and 6.9a): abilities, the Nova, status beats, area blasts and the last drawn weapon
# pieces start on the ship and come from the baked sets.
#   abilities  each cue sits on the part that does the work (bells, flanks, muzzles, cage, wounds, crown), none on the centre
#   nova       Ember Hammer by default, charged at the bow, baked from charge to blast
#   status     ticks, regrowth, cues, area blasts, the Acid Thorn and late bursts draw no code ring, sprite or streak
#   weapons    the Doom is the baked tube in its eclipse style, no drive dot or corona on a baked body, one wake for all torpedoes
#   cores      Chorus and Directorate hit hearts keep their colour under a ceiling, and a Chorus wound throws no streak
#   stream     abilities, commands and the Nova leave fx.rng where they found it
#   4212       the last drawn hit pieces (vent jet, beam harmonics, glance glow) are baked, Low keeps the substance cards,
#              Pyre and station blasts take their own recipe, every metal heart has a ceiling, and the cues are warmed
#   teardown   nothing is left behind
# Run: godot --headless --path godot --script res://fx/test/vfx_integrity_combat_abilities_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const SPECIAL := preload("res://fx/fx_special.gd")
const STATUS := preload("res://fx/fx_status_tick.gd")
const THORN := preload("res://fx/fx_acid_thorn.gd")
const MISS := preload("res://fx/layers/miss.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const DEBRIS := preload("res://fx/layers/debris.gd")
const FACTIONS := ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]
const DT := 1.0 / 60.0
const HULL := Vector3(40, 8, 14)
const BOW := Vector3(21, 0, 0)
const TUBE := Vector3(12, 0, 7.5)

var failures := 0
var world: Node3D


func _init() -> void:
	GUARD.arm(self, "vfx_integrity_combat_abilities_check", 240.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("ok: " if ok else "FAIL: ") + what)
	if not ok:
		failures += 1


func _fx(calm := false, quality := "max") -> FX:
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0, 60, 60), Vector3.ZERO)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": quality, "shake": 0.0, "seed": 4197, "reduce_flashing": calm})
	fx.spr_kinds = {}
	fx.step(DT)
	return fx


func _ship(fx: FX, id: String, at: Vector3, faction: String, shielded := false):
	var body := Node3D.new()
	world.add_child(body)
	body.position = at
	var box := BoxMesh.new()
	box.size = HULL
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": [mi], "cut_on_arrival": false, "shielded": shielded})
	return fx.ship(id)


# The stage goes first, its ships after: the order battle.gd uses.
func _drop(fx: FX) -> void:
	fx.release(false)
	for n in world.get_children():
		n.free()


func _kind(m: MeshInstance3D) -> String:
	for key in ["lw_kind", "combat_vfx_asset"]:
		if m.has_meta(key):
			return str(m.get_meta(key, ""))
	return str(m.get_meta("pic_key", ""))


# Every baked picture on screen now: kind and world place.
func _cards() -> Array:
	return world.find_children("*", "MeshInstance3D", true, false).filter(func(m: MeshInstance3D) -> bool:
		return m.visible and not _kind(m).is_empty()).map(func(m: MeshInstance3D) -> Dictionary:
			return {"kind": _kind(m).get_slice("|", _kind(m).get_slice_count("|") - 1), "p": m.global_position, "m": m})


func _has(cards: Array, kind: String) -> bool:
	return cards.any(func(c: Dictionary) -> bool: return c["kind"] == kind)


func _drawn(fx: FX) -> Array:
	return [fx.pools["rng"].emitted, fx.pools["stk"].emitted, fx.pools["spr"].emitted, fx.pools["smk"].emitted]


# Plays a cue for `span` seconds and returns every card it showed, each at the place it first stood.
func _watch(fx: FX, span: float) -> Array:
	var seen := {}
	var until: float = fx.now + span
	while fx.now < until:
		fx.step(DT)
		for c in _cards():
			var born = (c["m"].material_override as ShaderMaterial).get_shader_parameter("born") if c["m"].material_override is ShaderMaterial else 0
			var key := "%d|%s|%s" % [c["m"].get_instance_id(), born, c["kind"]]
			if not seen.has(key):
				seen[key] = c
	return seen.values()


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	# the caches every stage shares fill once, before the orphan count starts
	_abilities(false)
	await process_frame
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_abilities(true)
	_nova()
	_status()
	_weapons()
	_cores()
	_hardening_4212()
	await process_frame
	await process_frame
	var left := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) - orphans
	_check(left <= 0 and world.get_child_count() == 0, "every stage takes its effects with it (%d orphans)" % left)
	world.free()
	FX.clear_static()
	print("vfx_integrity_combat_abilities_check: ", "%d failed" % failures if failures else "all ok")
	quit(1 if failures else 0)


# ---------------------------------------------------------------- fix 1: abilities on the part that does the work

func _abilities(calm: bool) -> void:
	for faction: String in (["sunward", "chorus"] if calm else FACTIONS):   # calm changes power only, so two fleets cover it
		for row in [["overburn", "bells"], ["frenzy", "bells"], ["evasive", "flanks"], ["focus", "muzzles"], ["reload", "tubes"],
				["rearm", "tubes"], ["surge", "cage"], ["repair", "wounds"], ["regrow", "wounds"], ["reclaim", "wounds"],
				["pulse", "crown"], ["command", "crown"]]:
			var fx := _fx(calm)
			var s = _ship(fx, "T", Vector3(30, 5, -12), faction, true)
			s.hull.points["gun"] = [{"p": BOW, "f": Vector3.RIGHT, "slot": 0, "i": 0, "weapon": "macro"},
				{"p": TUBE, "f": Vector3(0, 0, 1), "slot": 1, "i": 1, "weapon": "torp"}]
			var drawn := _drawn(fx)
			var state: int = fx.rng.state
			var glow: float = s._shield_until
			if row[0] == "command":
				fx.command("T")
			else:
				fx.ability("T", row[0])
			var cards := _watch(fx, 0.6)
			var name := "%s %s%s" % [faction, row[0], " calm" if calm else ""]
			var part: String = row[1] if row[1] != "cage" or s._shield_mat != null else "crown"   # no shield fitted, no cage to light
			var local := cards.map(func(c: Dictionary) -> Vector3: return (s.root as Node3D).to_local(c["p"]))
			var placed := false
			match part:
				"bells": placed = local.all(func(p: Vector3) -> bool: return p.x < -0.45 * HULL.x)
				"flanks": placed = local.all(func(p: Vector3) -> bool: return absf(p.z) > 0.45 * HULL.z) \
					and local.any(func(p: Vector3) -> bool: return p.z > 0.0) and local.any(func(p: Vector3) -> bool: return p.z < 0.0)
				"muzzles": placed = local.all(func(p: Vector3) -> bool: return minf(p.distance_to(BOW), p.distance_to(TUBE)) < 0.5) \
					and local.any(func(p: Vector3) -> bool: return p.distance_to(BOW) < 0.5) and local.any(func(p: Vector3) -> bool: return p.distance_to(TUBE) < 0.5)
				"tubes": placed = local.all(func(p: Vector3) -> bool: return p.distance_to(TUBE) < 0.5)
				"wounds": placed = local.all(func(p: Vector3) -> bool: return _off_plate(p) < 1.0)
				"crown": placed = local.all(func(p: Vector3) -> bool: return p.y > 0.45 * HULL.y and _off_plate(p) < 2.0)
				"cage": placed = local.is_empty() and float(s._shield_until) > maxf(glow, fx.now - 0.6)
			_check(placed and (part == "cage" or not local.is_empty()), "%s sits on its %s (%d cards)" % [name, part, local.size()])
			_check(_drawn(fx) == drawn and fx.spr_kinds.is_empty(), name + " draws no code ring, sprite or streak")
			_check(fx.rng.state == state, name + " leaves the effect stream where it was")
			_drop(fx)
	# a hull whose shield is gone has no cage to light
	var bare := _fx(calm)
	_ship(bare, "T", Vector3.ZERO, "meridian")
	bare.ability("T", "surge")
	_check(_has(_watch(bare, 0.3), "lw_muzzle_ring") and bare.pools["rng"].emitted == 0, "a surge with no cage shows on the crown plating")
	_drop(bare)
	# a real wound is where the repair goes
	var hurt := _fx(calm)
	var h = _ship(hurt, "T", Vector3.ZERO, "sunward")
	hurt.hull_mark("T", "macro", 2, Vector3(-9, 0.5, 7), Vector3(0, 0, -1), 0)
	var marks: Array = h._marks.map(func(m) -> Vector3: return m.c)
	var sites := SPECIAL.wound_sites(h, 4)
	_check(not marks.is_empty() and sites[0]["wound"] and (sites[0]["p"] as Vector3).distance_to(marks[-1]) < 0.01, "a repair works on the newest wound first")
	_drop(hurt)


func _off_plate(p: Vector3) -> float:
	var q := p.abs() - HULL * 0.5
	return Vector3(maxf(q.x, 0), maxf(q.y, 0), maxf(q.z, 0)).length() + absf(minf(maxf(q.x, maxf(q.y, q.z)), 0.0))


# ---------------------------------------------------------------- fix 2: the authored Nova

func _nova() -> void:
	_check(SPECIAL.NOVA_DEFAULT == "ember_hammer" and not "" in SPECIAL.NOVA_STYLES, "the Nova has no legacy stub style")
	for faction: String in FACTIONS:
		var fx := _fx()
		var s = _ship(fx, "T", Vector3(4, 2, 0), faction)
		_check(fx.nova_look == "ember_hammer", faction + " fires Ember Hammer unless told otherwise")
		var drawn := _drawn(fx)
		var state: int = fx.rng.state
		var bow: Vector3 = s.to_world(s.hull.bow)
		var target := Vector3(90, 2, 15)
		var lands := fx.nova("T", target)
		var charge := _watch(fx, SPECIAL.NOVA_CHARGE * 0.8)
		_check(_has(charge, "lw_muzzle_gather_lance") and charge.all(func(c: Dictionary) -> bool: return (c["p"] as Vector3).distance_to(bow) < 1.0),
			faction + " Nova charges at the bow and nowhere else")
		var flight := _watch(fx, lands - fx.now - 0.02)
		_check(_has(flight, "wpn_trail_exhaust_plume") and not _has(flight, "nova_core") and not _has(flight, "nova"), faction + " Nova flies with a baked wake and lands once")
		var blast := _watch(fx, 0.2)
		_check(blast.any(func(c: Dictionary) -> bool: return str(c["m"].get_meta("fx_picture_kind", "")) == "nova_core" and (c["p"] as Vector3).distance_to(target) < 2.0)
			and _has(blast, "lw_shield_break_ring"), faction + " Nova lands as the faction's baked core and break hoop")
		_check(_drawn(fx) == drawn and not fx.spr_kinds.has(SH.SPR_NOVA_LEGACY) and fx.spr_kinds.is_empty(), faction + " Nova draws no code shape from charge to blast")
		_check(fx.rng.state == state, faction + " Nova leaves the effect stream where it was")
		_drop(fx)


# ---------------------------------------------------------------- fix 3: status, area, thorn and late bursts

func _status() -> void:
	var targets := [Vector3(17, 0, 0), Vector3(-8, 0, 15)]
	for faction: String in FACTIONS:
		for job: String in ["fire", "acid", "tidal", "storm", "hull_regen", "shield_regen", "cue acid", "cue pyre", "cue shred",
				"aoe e_spread", "aoe chain_boom", "aoe ram_splash", "aoe ion_pulse", "aoe arcs_warm", "aoe pyre_nova",
				"aoe station_fire", "thorn", "thorn shield", "late torp", "late star"]:
			if job == "shield_regen" and faction in ["chorus", "eclipse"]:
				continue   # these hulls carry no shield
			var fx := _fx()
			var s = _ship(fx, "T", Vector3.ZERO, faction, job == "shield_regen")
			s.set_meta("acid_spots", [[Vector3(0, 4, 0), 0.0, Vector3.UP]])
			fx.well = Vector3(60, -4, 30)
			var drawn := _drawn(fx)
			var contact := {"p": Vector3(0, 4, 0), "n": Vector3.UP, "shield": job == "thorn shield"}
			match job:
				"fire", "acid", "tidal", "storm": fx.tick("T", job)
				"hull_regen": STATUS.hull_regen_pulse(fx, s, faction, 12.0)
				"shield_regen": STATUS.shield_regen_pulse(fx, s, faction)
				"thorn", "thorn shield": THORN.impact(fx, contact, fx.now, Color(0.7, 0.9, 0.2), 1.0, s)
				"late torp", "late star": MISS._detonate_ordnance(fx, WEAP, job.trim_prefix("late "), faction, Vector3(0, 9, 0), fx.now, Color.WHITE, Vector3.RIGHT, 1.0, true)
				_:
					if job.begins_with("cue "): STATUS.status_apply_cue(fx, s, job.trim_prefix("cue "))
					else: WEAP.aoe_blast(fx, Vector3.ZERO, targets, job.trim_prefix("aoe "), faction)
			var lit: bool = not fx._lev.is_empty()
			var cards := _watch(fx, 0.35)
			_check(_drawn(fx)[0] == drawn[0], "%s %s draws no code ring" % [faction, job])
			for kind: int in [8, 15, 18, 20, SH.TICK_DROPLET, SH.TICK_EMBER]:
				_check(not fx.spr_kinds.has(kind), "%s %s draws no sprite of kind %d" % [faction, job, kind])
			# the shield itself, or a bare light, is the whole answer for these beats
			_check(not cards.is_empty() or lit or s._shield_until > fx.now, "%s %s still shows" % [faction, job])
			_drop(fx)


# ---------------------------------------------------------------- fix 4: the last drawn weapon pieces

func _weapons() -> void:
	# the Doom at every quality, with the layer split off too (the old comparison mode), and as a far volley the director thins
	var split := OS.get_environment("VS_LAYER_SPLIT")
	for row in [["max", ""], ["low", ""], ["max", "off"], ["low", "off"], ["max", "far"]]:
		if row[1] == "off":
			OS.set_environment("VS_LAYER_SPLIT", "off")
			LAYERS.reset()
		var fx := _fx(false, row[0])
		var far := Vector3(0, 0, 900) if row[1] == "far" else Vector3.ZERO
		_ship(fx, "A", Vector3(-45, 0, 0) + far, "eclipse")
		_ship(fx, "B", Vector3(45, 0, 0) + far, "meridian")
		if row[1] == "far":   # a busy board, so thinning is live
			for i in 6:
				fx.volley("B", "battery", "A", {"weapon_id": "macro", "shots": [true], "hits": [{"hull": 1, "shield": 0, "section": "mid"}]})
		var arcs: int = fx.pools["arc"].emitted
		var tag := "%s%s" % [row[0], (" " + row[1]) if row[1] != "" else ""]
		fx.volley("A", "lance", "B", {"weapon_id": "doom", "shots": [true], "hits": [{"hull": 20, "shield": 0, "section": "mid"}]})
		var styles := {}
		for i in 90:
			fx.step(DT)
			for beam: Dictionary in fx.dstate.get("w2_beams", []):
				var mi: MeshInstance3D = beam["mi"]
				styles[float((mi.material_override as ShaderMaterial).get_shader_parameter("style"))] = mi.mesh == WEAP._w2_glb_mesh(fx, WEAP.W2_BEAM_TUBE_FILE)
		_check(styles == {4.0: true} and fx.pools["arc"].emitted == arcs,
			"%s: the Doom is the baked beam tube in its eclipse style, with no arc ribbon (%s)" % [tag, styles])
		_drop(fx)
		OS.set_environment("VS_LAYER_SPLIT", split)
		LAYERS.reset()

	var fx := _fx()
	var kits := 0
	var baked := 0
	for faction: String in FACTIONS:
		for look: String in ["torp", "rockets", "star"]:
			if look != "star" and not FileAccess.file_exists(WEAP.munition_path(faction, look)):
				continue   # no fleet of theirs fields this round
			var node := WEAP._projectile_body(fx, look, 1.0, Color.WHITE, faction)
			var motor: ShaderMaterial = node.get_meta("motor", null)
			var drives := node.find_children("*", "MeshInstance3D", true, false).filter(func(m: MeshInstance3D) -> bool: return m.material_override == motor)
			var finished: bool = node.has_meta("baked_body") or node.has_meta("kit")
			kits += int(node.has_meta("kit"))
			baked += int(node.has_meta("baked_body"))
			_check(finished and motor != null and drives.size() == 1 and not drives[0].visible, "%s %s carries a finished body and shows no drive dot" % [faction, look])
			_check(not node.has_meta("baked_body") or not node.has_meta("corona_mat"), "%s %s has no code corona round its baked body" % [faction, look])
	_check(kits > 0 and baked > 0, "both kinds of finished body were looked at (%d kits, %d baked)" % [kits, baked])
	_drop(fx)

	for row in [["chorus", "max"], ["eclipse", "max"], ["meridian", "max"], ["chorus", "low"], ["eclipse", "low"], ["meridian", "low"]]:
		var faction: String = row[0]
		var low: bool = row[1] == "low"
		fx = _fx(false, row[1])
		_ship(fx, "A", Vector3(-45, 0, 0), faction)
		_ship(fx, "B", Vector3(45, 0, 0), "sunward")
		fx.volley("A", "torp", "B", {"weapon_id": "torp", "shots": [true], "hits": [{"hull": 5, "shield": 0, "section": "mid"}]})
		var wakes := []
		var ribbons := 0
		var tint := Vector3.ZERO
		for i in 75:
			fx.step(DT)
			for p: Dictionary in fx.dstate.get("proj", []):
				ribbons += int(p.has("trail"))
				tint = Vector3(p["eng"].r, p["eng"].g, p["eng"].b)
			for c in _cards():
				# on Low, where the combat cards are not loaded, the wake is the baked cool puff every faction leaves there
				if c["kind"] == "wpn_trail_exhaust_plume" and not low:
					wakes.append((c["m"].material_override as ShaderMaterial).get_shader_parameter("tint"))
				elif low and c["kind"] == "cool" and c["m"].material_override.get_shader_parameter("weapon_tint") is Vector3:
					wakes.append(c["m"].material_override.get_shader_parameter("weapon_tint"))
		_check(not wakes.is_empty() and ribbons == 0 and wakes.any(func(w: Vector3) -> bool: return w.normalized().is_equal_approx(tint.normalized())),
			"%s %s: torpedo burns the baked wake in its own engine colour, with no drawn ribbon (%d, %d)" % [faction, row[1], wakes.size(), ribbons])
		_drop(fx)


# ---------------------------------------------------------------- fix 5: hit cores and Chorus streaks

func _cores() -> void:
	for faction: String in ["chorus", "meridian", "sunward"]:
		for gun in [["battery", "macro"], ["lance", "lance"], ["torp", "torp"]]:
			var fx := _fx()
			_ship(fx, "A", Vector3(-45, 0, 12), "sunward")
			_ship(fx, "B", Vector3(20, 0, 0), faction)
			fx.sync_ship("B", {"hp": 60.0, "maxHp": 100.0, "sh": [0, 0, 0, 0]})
			fx.step(DT)
			var hit := {"hull": 45.0, "shield": 0.0, "sec": "mid", "quad": 1, "crit": true}
			var res: Dictionary = fx.volley("A", gun[0], "B", {"weapon_id": gun[1], "shots": [true, true], "hits": [hit, hit], "pd": 0})
			var due: float = fx.now + float(res["impacts"][0])
			while fx.now < due - DT:
				fx.step(DT)
			var tissue := false
			var vented := false
			var baked_vent := false
			var hearts := []
			var peaks := []
			var blasts := 0
			while fx.now < due + 0.5:
				fx.step(DT)
				# the vent jet goes to the struck hull's own heat pool, so read the sprite kind of the last one sent there
				for pool in (fx.dstate.get("heat_pools", {}) as Dictionary).values():
					vented = vented or pool.last_packet.size() > 18 and int(pool.last_packet[18]) == SH.VENT_JET
				for m: MeshInstance3D in world.find_children("*", "MeshInstance3D", true, false):
					if m.visible and str(m.get_meta("pic_key", "")).begins_with("impact|"):
						hearts.append((m.material_override as ShaderMaterial).get_shader_parameter("impact_heart"))
						peaks.append(float((m.material_override as ShaderMaterial).get_shader_parameter("impact_peak")))
					blasts += int(m.visible and m.get_meta("pilot_kind", "") == "lw_flash_sunward_heavy_hit")
					tissue = tissue or m.visible and _kind(m) == "motes_tissue"
					baked_vent = baked_vent or m.visible and _kind(m) == "lw_muzzle_heat"
			var name := "%s hull struck by %s" % [faction, gun[1]]
			# issue 4520: a torpedo on any hull, and a shell on Sunward, show the authored blast in place of the heart card
			var authored: bool = gun[0] == "torp" or (faction == "sunward" and gun[0] == "battery")
			var shown: bool = blasts > 0 if authored else not hearts.is_empty()
			if faction == "chorus":
				_check(shown and hearts.all(func(c: Vector3) -> bool: return c.x > c.y and c.y > c.z and c.z < 0.4) and peaks.all(func(v: float) -> bool: return v <= 1.2),
					"%s keeps an ochre heart under its ceiling (%d cards, %d authored blasts)" % [name, hearts.size(), blasts])
				_check(not vented, name + " throws no straight vent streak")
				# a torpedo opens its wound at the blast and throws its own wet matter, so it never vents
				_check(tissue or gun[0] == "torp", name + " sheds tissue")
			elif faction == "meridian":
				_check(shown and hearts.all(func(c: Vector3) -> bool: return c.z > c.y and c.y > c.x and c.x < 0.7) and peaks.all(func(v: float) -> bool: return v <= 2.0),
					"%s keeps a blue-white heart under its ceiling (%d cards, %d authored blasts)" % [name, hearts.size(), blasts])
			else:
				# issue 4212: a Sunward heart is hot gold-white under its own ceiling (no 64.0 white card), and the wound vents
				# as the baked heat and thrown substance, never the drawn vent jet
				_check(shown and hearts.all(func(c: Vector3) -> bool: return c.x >= c.y and c.y >= c.z and c.z > 0.5) and peaks.all(func(v: float) -> bool: return v <= 2.6 + 1e-4),
					"%s keeps a hot heart under its ceiling (%d cards, %d authored blasts)" % [name, hearts.size(), blasts])
				_check(not vented and (baked_vent or gun[0] != "lance"), name + " vents as baked heat, never the drawn vent jet")
			_drop(fx)
	var glow := WEAP.CHORUS_WEEP
	_check(glow.r > glow.g and glow.g > glow.b * 2.0, "Chorus ichor is ochre to olive, not lime")
	# the heart table has to reach the picture: one card per faction, read straight back
	var fx := _fx()
	var found := {}
	for faction: String in ["chorus", "meridian"]:
		var s = _ship(fx, faction, Vector3(0, 0, 40 if faction == "chorus" else -40), faction)
		WEAP._staged_hit(fx, s, s.to_world(Vector3(0, 4, 0)), fx.now, false, 1.0, Vector3.UP, 12.0)
		fx.step(DT)
		for m: MeshInstance3D in world.find_children("*", "MeshInstance3D", true, false):
			if m.visible and str(m.get_meta("pic_key", "")).begins_with("impact|"):
				found[(m.material_override as ShaderMaterial).get_shader_parameter("impact_heart")] = true
	for faction: String in ["chorus", "meridian"]:
		var want: Color = WEAP.HIT_HEART[faction][0]
		_check(found.has(Vector3(want.r, want.g, want.b)), faction + " hit card carries its own heart colour")
	_drop(fx)


# ---------------------------------------------------------------- issue 4212: pre-export hardening, PR 2

func _hardening_4212() -> void:
	# Pyre of Stars and a station's own volley take their own recipes, not the torpedo spread's
	_check(WEAP._norm_aoe_kind("pyre_nova") == "nova" and WEAP._norm_aoe_kind("station_fire") == "station",
		"Pyre and station blasts normalise to the nova and station recipes")
	# every metal hull's hit heart has a bounded, near white ceiling, held softer than lit
	for faction: String in ["sunward", "hullbreakers", "glasswrights", "eclipse"]:
		var row: Array = WEAP.HIT_HEART.get(faction, [])
		_check(row.size() == 3 and float(row[1]) <= 3.0 and float(row[2]) < float(row[1]) and (row[0] as Color).b > 0.4,
			faction + " hit heart is bounded and near white (%s)" % str(row))
	# beam harmonics: three baked hoops, no drawn ring, and fx.rng moves on by the three draws the rings took
	var fx := _fx()
	var probe: int = fx.rng.state
	for i in 3:
		fx.rng.randf()
	var expect: int = fx.rng.state
	fx.rng.state = probe
	var drawn := _drawn(fx)
	WEAP._harmonics(fx, Vector3.ZERO, Vector3.RIGHT, 40.0, fx.now, 0.4, Color(0.6, 0.8, 1.0), 1.0,
		{"from": Vector3.ZERO, "dir": Vector3.RIGHT, "pictures": [], "particles": []})
	_check(fx.rng.state == expect, "beam harmonics leave fx.rng three draws on, as the drawn rings did")
	var cards := _watch(fx, 0.2)
	_check(_drawn(fx)[0] == drawn[0] and cards.filter(func(c: Dictionary) -> bool: return c["kind"] == "lw_muzzle_ring").size() == 3,
		"beam harmonics are three baked hoops and no drawn ring")
	_drop(fx)
	# an armour glance pops a baked contact card, not a drawn glow
	fx = _fx()
	var t = _ship(fx, "T", Vector3.ZERO, "meridian")
	probe = fx.rng.state
	WEAP._ricochet(fx, t, Vector3(0, 4, 0), Vector3.UP, Vector3(1, -0.2, 0), fx.now, 1.0)
	cards = _watch(fx, 0.15)
	_check(not fx.spr_kinds.has(18) and _has(cards, "lw_muzzle_pop"), "an armour glance pops the baked contact card, no drawn glow")
	_drop(fx)
	# Low keeps the substance cards, so a Low hit throws authored matter and never the code embers
	for faction: String in ["hullbreakers", "eclipse", "chorus"]:
		fx = _fx(false, "low")
		_ship(fx, "T", Vector3.ZERO, faction)
		var card: String = DEBRIS.SUBSTANCE.card(faction)
		WEAP._substance_motes(fx, faction, Vector3(0, 4, 0), Vector3.UP, Vector3.RIGHT, fx.now, 1.0, 6, 20.0, "glance", 4)
		cards = _watch(fx, 0.2)
		_check(_has(cards, card) and not fx.spr_kinds.has(SH.TICK_EMBER), "%s Low hit throws its baked %s, no code embers" % [faction, card])
		_check(DEBRIS.warm_paths_for([faction], true).keys().any(func(k: String) -> bool: return k.contains(card)),
			"%s Low cover warms %s" % [faction, card])
		_drop(fx)
	# a Low Chorus regrowth or Eclipse reclaim keeps its energy on the wounds and its motes, never the code embers (Astra, PR 4214)
	for row in [["chorus", "regrow"], ["eclipse", "reclaim"]]:
		fx = _fx(false, "low")
		_ship(fx, "T", Vector3.ZERO, row[0])
		fx.ability("T", row[1])
		cards = _watch(fx, 0.6)
		var energy := cards.filter(func(c: Dictionary) -> bool: return c["kind"] == "wpn_impact_energy_core").size()
		var thrown := cards.filter(func(c: Dictionary) -> bool: return c["kind"] == DEBRIS.SUBSTANCE.card(row[0])).size()
		_check(energy > 0 and thrown > 0 and not fx.spr_kinds.has(SH.TICK_EMBER),
			"%s Low %s draws %d energy and %d substance cards, no code embers" % [row[0], row[1], energy, thrown])
		var warmed := false
		for m in DEBRIS.warm_mats(fx, [row[0]]):
			var atlas = m.get_shader_parameter("atlas") if m is ShaderMaterial else null
			warmed = warmed or (atlas is Texture2D and (atlas as Texture2D).resource_path.contains("wpn_impact_energy_core"))
		_check(warmed, "%s Low cover compiles the repair energy card" % row[0])
		_drop(fx)
	_check(not DEBRIS.warm_paths_for([], false).keys().any(func(k: String) -> bool: return k.contains("motes_")),
		"an unscoped debris cover asks for no substance card (the combat cover's set is unchanged)")
	# the cues' own cards are warmed on every fleet
	var warm: Dictionary = SPECIAL.warm_paths_for(["sunward"])
	for kind: String in ["lw_muzzle_gather_lance", "lw_muzzle_core_lance", "lw_shield_break_ring", "lw_muzzle_pop", "wpn_muzzle_flash_heavy"]:
		_check(warm.keys().any(func(k: String) -> bool: return k.contains(kind)), "Sunward warms " + kind)
