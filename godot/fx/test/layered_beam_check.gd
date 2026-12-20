extends SceneTree
## Issue 2047: exercise the live volley route and inspect the GPU payloads before they upload.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const SOURCE := Vector3(-26, 0, 0)
const TARGET := Vector3(26, 0, 0)

var failures := 0
var world: Node3D
var fx: FX


func _init() -> void:
	GUARD.arm(self, "layered_beam_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + message)


func _setup(calm: bool) -> void:
	world = Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 140, 96)
	cam.look_at(Vector3.ZERO)
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max", "reduce_flashing": calm, "seed": 2047})
	fx.flash_area_logging = true


# off is the index of the particle field in fx_pool.pack, not a readback of the dummy renderer.
func _rows(key: String, off: int, kind: int) -> Array[PackedFloat32Array]:
	var pool: POOLS.Pool = fx.pools[key]
	var rows: Array[PackedFloat32Array] = []
	for i in pool.n_pending:
		var start: int = i * pool.vpp * POOLS.STRIDE
		if is_equal_approx(pool.pending[start + off], float(kind)):
			rows.append(pool.pending.slice(start, start + POOLS.STRIDE))
	return rows


func _position(row: PackedFloat32Array) -> Vector3:
	return Vector3(row[4], row[5], row[6])


func _tint(row: PackedFloat32Array) -> Vector3:
	return Vector3(row[12], row[13], row[14])


func _staging_diameter(row: PackedFloat32Array, age: float, scales_floor: bool) -> float:
	# Headless cannot draw the shader. Apply its cubic easing and floor to the live ring's packed sizes.
	var size := lerpf(row[16], row[17], 1.0 - pow(1.0 - age, 3.0))
	var profile := size / maxf(maxf(row[16], row[17]), 0.0001) if scales_floor else 1.0
	return maxf(size / FX.DEATH.STAGING_UNITS_PER_PIXEL, 36.0 * profile)


func _advance(seconds: float) -> void:
	for i in ceili(seconds * 60):
		fx.step(1.0 / 60.0)
		await process_frame


func _release() -> void:
	fx.release()
	world.queue_free()
	await process_frame


func _beam(weapon: String, faction: String, kind: int, expected_lenses: int, calm: bool) -> void:
	_setup(calm)
	var label := "%s/%s%s" % [faction, weapon, " calm" if calm else ""]
	var opts := {"weapon_id": weapon, "faction": faction, "shots": [false]}
	var volley := fx.volley_at(SOURCE, "battery" if weapon == "turret" else "lance", TARGET, opts)
	if (volley.get("fires", []) as Array).size() != 1:
		_check(false, label + " fired no shot")
		await _release()
		return
	var fire: float = volley.fires[0]
	var beam_key := "nlance" if weapon == "nlance" else "rib"
	var shaft := _rows(beam_key, 7, kind)
	_check(shaft.size() == 1, label + " emits one layered shaft in the expected pool")
	if not shaft.is_empty():
		var p := shaft[0]
		var dir := Vector3(p[8], p[9], p[10])
		_check(_position(p).is_equal_approx(SOURCE) and (SOURCE + dir * p[11]).is_equal_approx(TARGET),
			label + " stays pinned to muzzle and aim")
		_check(is_equal_approx(p[0], fire) and is_equal_approx(float(volley.impacts[0]) - fire, 0.03),
			label + " uses the shot and contact clocks")
		if weapon == "lance":
			_check(p[16] > p[17], label + " tapers toward the contact")
			var faction_col: Color = fx.faction_info(faction).weapon
			_check(Vector3(p[12], p[13], p[14]).normalized().is_equal_approx(Vector3(faction_col.r, faction_col.g, faction_col.b).normalized()),
				label + " uses the firing faction palette")
	var glass := faction == "glasswrights"
	var rings := _rows("rng", 18, SH.RING_HARMONIC if glass else 3)
	var harmonic := SH.RING.get_slice("if (rk == 6)", 1).get_slice("}", 0)
	var scales_floor := (harmonic.contains("size / max(max(a3.x, a3.y), 1e-4)")
		and harmonic.contains("px_world(36.0 * profile, dv, PROJECTION_MATRIX)"))
	var charge := 0
	var travel := 0
	for ring in rings:
		if ring[7] < fire - 0.0001 and _position(ring).distance_to(SOURCE) < 2.0 and ring[1] < 0.0:
			charge += 1
			if glass:
				_check(_staging_diameter(ring, 0.75, scales_floor) < _staging_diameter(ring, 0.0, scales_floor) * 0.5,
					"H3: " + label + " charge converges at camera 170 even when floored")
		elif ring[7] >= fire - 0.0001 and ring[1] > 0.0:
			travel += 1
			_check(is_equal_approx(ring[1] * ring[11], SOURCE.distance_to(TARGET)),
				label + " harmonic does not overshoot the contact")
			_check(_staging_diameter(ring, 0.15, scales_floor) > _staging_diameter(ring, 0.0, scales_floor),
				"H3: " + label + " travelling wavefront grows from launch at camera 170")
	# issue 2436: with the muzzle layer on, the charge is its baked gather piece (fx/layers/muzzle.gd), checked below
	var LYM = preload("res://fx/fx_layers.gd").mod("muzzle")
	if LYM == null:
		_check(charge > 0, label + " gathers at the emitter before firing")
	# issue 4212 (RULEBOOK 6.9a): Pulsar's three wavefronts are baked hoops now (fx_weapons._harmonics), counted below; no beam
	# sends a drawn ring down itself
	_check(travel == 0, label + " sends no drawn wavefront ring down the beam")
	var lenses := _rows("dst", 18, SH.DISTORT_BEAM)
	_check(lenses.size() == expected_lenses, label + " lens count matches beam profile")
	var last := SOURCE.x
	for lens in lenses:
		var at := _position(lens)
		_check(at.x > last and at.x < TARGET.x and is_zero_approx(at.y) and is_zero_approx(at.z) and lens[7] >= fire,
			label + " lenses run down the shaft instead of a broad screen wash")
		last = at.x
	if glass:
		_check(SH.RIBBON.contains("unshaded") and SH.RING.contains("unshaded"),
			label + " Glasswright dispersion and shimmer emit light; refraction is allowed (R555)")
	var hoops := 0
	if LYM == null:
		hoops = await _hoops(fire, fire + 0.60)
		await _advance(0.10)
	else:
		await _advance(fire - 0.03)
		var gathers := 0
		for n in fx.get_children():
			if n is MeshInstance3D and n.visible and String(n.name).begins_with("fx_weapon_lw_muzzle_gather_lance") \
					and (n as Node3D).global_position.distance_to(SOURCE) < 2.0 \
					and float(((n as MeshInstance3D).material_override as ShaderMaterial).get_shader_parameter("born")) < fire:
				gathers += 1
		_check(gathers > 0, label + " gathers at the emitter before firing (muzzle layer piece)")
		hoops = await _hoops(fire, 0.60)
		await _advance(0.13)
	_check(hoops == (3 if weapon == "pulsar" else 0), label + " only Pulsar sends three baked hoops down the beam (%d)" % hoops)
	if calm:
		_check(fx.flash_area_log.is_empty() and fx.flash_log.is_empty(), label + " books no hard flashes in Reduce Flashing")
	print("  checked ", label)
	await _release()


# Issue 4212: steps `seconds` and counts the baked muzzle hoops that start at or after the shot, each once.
func _hoops(fire: float, seconds: float) -> int:
	var seen := {}
	for i in ceili(seconds * 60):
		fx.step(1.0 / 60.0)
		await process_frame
		for n in fx.get_children():
			if n is MeshInstance3D and n.visible and str(n.get_meta("pic_key", "")) == "wgas|lw_muzzle_ring":
				var born := float(((n as MeshInstance3D).material_override as ShaderMaterial).get_shader_parameter("born"))
				if born >= fire - 0.0001:
					seen["%d|%.4f" % [n.get_instance_id(), born]] = true
	return seen.size()


func _add_ship(id: String, at: Vector3, faction: String, shielded: bool) -> void:
	var ship := Node3D.new()
	world.add_child(ship)
	ship.position = at
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(12, 3, 4)
	box.subdivide_width = 11
	box.subdivide_depth = 3
	mesh.mesh = box
	ship.add_child(mesh)
	fx.add_ship(id, ship, {"faction": faction, "cls": "Cruiser", "size": 1.0,
		"meshes": [mesh], "shielded": shielded})


func _shield_flares(weapon: String, faction: String) -> void:
	_setup(false)
	var thorn := weapon == "tendril"
	var attacker := "chorus" if thorn else "sunward"
	_add_ship("A", SOURCE, attacker, false)
	_add_ship("T", TARGET, faction, true)
	var result := fx.volley("A", "bio" if thorn else "lance", "T", {"weapon_id": weapon, "shots": [true],
		"hits": [{"shield": 5, "hull": 0, "section": "mid"}]})
	var tag := "%s into %s" % [weapon, faction]
	if result.get("points", []).size() != 1 or not result.hit_pts[0].is_finite():
		_check(false, tag + " reached the shield")
		await _release()
		return
	var p: Vector3 = result.points[0]
	var muzzle: Vector3 = result.muzzles[0].p
	var contact: Color = Color.WHITE if faction == "meridian" else SH.shield_contact_color(faction, FLOOK.shield(faction))
	var expected := Vector3(contact.r, contact.g, contact.b)
	var power: Color = FLOOK.weapon(attacker)
	var firing := Vector3(power.r, power.g, power.b).normalized()
	var muzzle_ok := false
	if thorn:   # issue 4197: the gland's glow is the baked muzzle heat now, not a drawn wet sprite
		var began: float = fx.now
		fx.now = float(result.fires[0]) - 0.1   # in the swell, before the thorn leaves
		fx._run_later()
		for n in fx.get_children():
			if n is MeshInstance3D and str(n.get_meta("pic_key", "")) == "wgas|lw_muzzle_heat" and bool(n.get_meta("pic_live", false)):
				var glow: Vector3 = n.material_override.get_shader_parameter("weapon_tint")
				if n.global_position.is_equal_approx(muzzle) and glow.normalized().is_equal_approx(firing):
					muzzle_ok = true
		fx.now = began
	else:
		for row in _rows("spr", 18, 13):
			if _position(row).is_equal_approx(muzzle) and _tint(row).normalized().is_equal_approx(firing):
				muzzle_ok = true
	_check(muzzle_ok, tag + " keeps the firing colour at the muzzle")
	if thorn:
		fx.now += float(result.impacts[0]) + 0.001
		fx._run_later()
		var pops := fx.get_children().filter(func(n):
			if not (n is MeshInstance3D): return false
			if str(n.get_meta("pic_key", "")) != "wgas|lw_muzzle_pop" or not bool(n.get_meta("pic_live", false)): return false
			return (n as MeshInstance3D).global_position.is_equal_approx(p))
		_check(not pops.is_empty() and pops.all(func(n):
			var m := (n as MeshInstance3D).material_override as ShaderMaterial
			if m == null: return false
			var tint: Variant = m.get_shader_parameter("weapon_tint")
			return tint is Vector3 and (tint as Vector3).is_equal_approx(expected)),
			"%s: shield flare 0 uses the shield contact tint" % tag)
	else:
		fx.now += float(result.done)
		fx._run_later()
		for kind in [13, 18]:
			var ends := _rows("spr", 18, kind).filter(func(row): return _position(row).is_equal_approx(p))
			_check(not ends.is_empty() and ends.all(func(row): return _tint(row).is_equal_approx(expected)),
				"%s: shield flare %d uses the shield contact tint" % [tag, kind])
	await _release()


func _null_contact(absorbed: bool, faction := "meridian", v2 := false) -> void:
	var old_v2 := OS.get_environment("VS_WOUNDS_V2")
	OS.set_environment("VS_WOUNDS_V2", "1" if v2 else "0")
	_setup(false)
	_add_ship("A", SOURCE, "eclipse", false)
	_add_ship("T", TARGET, faction, absorbed)
	var target = fx.ship("T")
	fx.dstate["hit_logging"] = true
	var result := fx.volley("A", "lance", "T", {"weapon_id": "nlance", "shots": [true],
		"hits": [{"shield": 5 if absorbed else 0, "hull": 0 if absorbed else 9, "section": "mid"}]})
	_check((result.get("impacts", []) as Array).size() == 1, "real null lance volley reaches the target")
	var wet := not FX.DEATH.rupture_palette(target).is_empty()
	if faction == "chorus" and not absorbed:
		fx.now += float(result.impacts[0])
		fx._run_later()
		var flares := _rows("spr", 18, 13).filter(func(row): return _position(row).distance_to(TARGET) < target.hull.L)
		_check(flares.is_empty() == wet and fx.pools["smk"].n_pending == 0,
			"null lance hits tissue without mist, and rupture replaces the older flare")
		for flare in flares:
			_check(flare[14] > flare[12] and flare[14] > flare[13], "null lance contact flares stay violet on tissue")
	await _advance(1.3)
	var label := "%s Null Lance on %s" % ["V2" if v2 else "legacy", faction]
	var parts := {}
	for mark: BREACH.Ent in target._marks:
		_check(mark.look == "nlance" and mark.style == BREACH.S_NLANCE and mark.kind == BREACH.K_SLOT and not mark.has_cut(),
			label + " uses the shared sealed Null Lance style")
		_check((mark.v2 >= 0) == v2, label + " keeps the Wounds V2 gate")
		parts[mark.part_i] = true
	var count := 0 if absorbed else (3 if v2 else 1)
	_check(target._marks.size() == count and parts.size() == count,
		label + " leaves %d distinct cuts (got %d)" % [count, target._marks.size()])
	var hit_notes: Array = fx.dstate.get("hit_log", [])
	_check(not hit_notes.any(func(note): return note.what == "heat"), "null lance does not apply the orange heat overlay")
	_check(hit_notes.filter(func(note): return note.what == "vent").size() == (0 if absorbed or wet else 1),
		"only a penetrating null lance on the legacy path leaves a pressure vent")
	if wet and not absorbed and FX.FX_LAYERS.on("debris"):
		_check(hit_notes.any(func(note): return note.what == "drop"), "null lance reaches organic debris")
	await _release()
	if old_v2.is_empty():
		OS.unset_environment("VS_WOUNDS_V2")
	else:
		OS.set_environment("VS_WOUNDS_V2", old_v2)


func _run() -> void:
	_check(SH.RING_HARMONIC == 6 and SH.RIB_NULL_LANCE == 11 and SH.DISTORT_BEAM == 2,
		"Build F uses its assigned ring, ribbon and distortion IDs")
	_check(BREACH.S_PRISM == 16 and BREACH.S_STAR == 17 and BREACH.S_NLANCE == 18,
		"Wounds V2 styles stay on their assigned IDs")
	var ring_vertex: String = SH.RING.get_slice("void vertex()", 1).get_slice("void fragment()", 0)
	var ring_fragment: String = SH.RING.get_slice("void fragment()", 1)
	_check(ring_vertex.contains("if (rk == 6)") and ring_fragment.contains("if (k == 6)"),
		"both ring shader stages use the harmonic ID")
	_check(ring_vertex.contains("px_world(36.0") and SH.COMMON.contains("return px * fx_px"),
		"the harmonic ring floor follows fx_px and turns off with the other floors")
	for calm in [false, true]:
		await _beam("lance", "sunward", SH.RIB_LANCE, 3, calm)
		await _beam("lance", "hullbreakers", SH.RIB_LANCE, 3, calm)
		await _beam("nlance", "eclipse", SH.RIB_NULL_LANCE, 5, calm)
		await _beam("ion", "meridian", SH.RIB_ION, 3, calm)
		await _beam("pulsar", "glasswrights", SH.RIB_PULSAR, 0, calm)
		await _beam("turret", "glasswrights", SH.RIB_NEEDLE, 0, calm)
	for faction in ["meridian", "hullbreakers"]:
		await _shield_flares("lance", faction)
		await _shield_flares("tendril", faction)
	await _null_contact(false)
	await _null_contact(true)
	await _null_contact(false, "chorus")
	await _null_contact(false, "meridian", true)
	await _null_contact(true, "meridian", true)
	if failures == 0:
		print("PASS: layered beam routing, charge, timing, harmonics, lenses, Glasswright emitted dispersion and null contact")
	quit(1 if failures else 0)
