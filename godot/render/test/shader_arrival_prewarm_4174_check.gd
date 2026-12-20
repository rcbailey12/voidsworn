extends SceneTree
# Issue 4174 (Phase 5B), headless: what a fight may still pay for a first use after the load cover, counted and planned.
# 1. fx_hull.gd grain means: the table is what the shipped maps measure, a battle reads no map back, an unknown one counts.
# 2. fx_atlas_stock.gd: a fetch that holds the main thread is counted with its phase; the cover drains what is required; a
#    faction that joins is protected from eviction.
# 3. fx.gd draw signatures: a known mesh in another paint kind, pass, overlay or faction is new; a copy of a known one is not.
# 4. fx.gd warm_arrival: a faction on known meshes still warms its files, munitions, cards and effects; it is sliced,
#    the scan of a hull of hundreds of parts too, and its file takers share one slice; a file still loading when the wait runs
#    out is never waited for on the main thread; it is invisible, moves no fx.rng, leaves the late watch and the phase as they were, and stops when the encounter ends.
# 5. A faction the stock evicted is read again: on the loader path of its next reinforcement, or under the next cover.
# 6. The curved shield patch and the additive, alpha, fitted and refractive shield paths: drawn warm, and in the bank.
# 7. battle_lens.gd: the warm-up arms one dispatch, survives a battle's reset meanwhile, and hands `enabled` back.
# 8. The opt-in scorch layer stays out of the production bank, its manifest and the default warm-up.
# What a real renderer compiles or stalls on is the PC's to measure; this holds the plan, the counters and the state.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const HULL := preload("res://fx/fx_hull.gd")
const STOCK := preload("res://fx/fx_atlas_stock.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")
const FX_LAYERS := preload("res://fx/fx_layers.gd")
const LENS := preload("res://fx/battle_lens.gd")
const LOOK := preload("res://render/look.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const BUILD_ASSETS := preload("res://render/build_assets.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const FACTIONS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]

# An fx whose slice runs out after a set number of looks at the clock (PR 4177 review round 2).
class CrossingFx extends "res://fx/fx.gd":
	var looks := 0

	func _arrival_left(_clock: Dictionary) -> int:
		looks -= 1
		return 1 if looks >= 0 else 0


var failures := 0
var _world: Node3D
var _cam: Camera3D


func _init() -> void:
	GUARD.arm(self, "shader_arrival_prewarm_4174_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok:
		failures += 1


func _run() -> void:
	_world = Node3D.new()
	root.add_child(_world)
	_cam = Camera3D.new()
	_world.add_child(_cam)
	_cam.current = true
	_test_grain()
	_test_stock()
	_test_lens()
	_test_shield_paths_and_scorch()
	STATIC_CACHES.clear_all()
	await _test_arrivals()
	_world.queue_free()
	await process_frame
	STATIC_CACHES.clear_all()
	print("shader arrival prewarm 4174: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)


# ---------------------------------------------------------------- 1. grain
func _test_grain() -> void:
	var reads := HULL.grain_readbacks
	for faction in FACTIONS:
		var maps: Array = LOOK.detail_maps(faction)
		_check(not maps.is_empty() and HULL.GRAIN_MEANS.has((maps[0] as Texture2D).resource_path), "%s: its grain map has a worked out mean" % faction)
		var mean := HULL.grain_mean(maps[0], 1.0)
		_check(mean > 0.2 and mean < 1.0 and is_equal_approx(HULL.grain_mean(maps[0], 0.5), lerpf(1.0, mean, 0.5)), "%s: the layer's share blends it (%.3f)" % [faction, mean])
	_check(HULL.grain_readbacks == reads, "no faction's grain map is read back")
	for path: String in HULL.GRAIN_MEANS:
		var tile := load(path) as Texture2D if ResourceLoader.exists(path, "Texture2D") else null
		var got := HULL.measure_grain(tile) if tile != null else -1.0
		_check(absf(got - float(HULL.GRAIN_MEANS[path])) < 0.002, "%s measures %.6f, the table says %.6f" % [path.get_file(), got, HULL.GRAIN_MEANS[path]])
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.5, 0.5, 0.5))
	var bench := ImageTexture.create_from_image(img)
	var first := HULL.grain_mean(bench, 1.0)
	_check(absf(first - Color(0.5, 0.5, 0.5).srgb_to_linear().r) < 0.01 and HULL.grain_readbacks == reads + 1, "an unknown map is measured once, and counted")
	HULL.grain_mean(bench, 1.0)
	_check(HULL.grain_readbacks == reads + 1, "and not again")


# ---------------------------------------------------------------- 2. the atlas stock
func _test_stock() -> void:
	STOCK.clear_static()
	var a := "res://fx/atlases/death/small/flash_color.png"
	var b := "res://fx/atlases/death/small/flash_flow.png"
	_check(STOCK.missing([a, b, a, "res://fx/atlases/no_such_4174.png"]) == ([a, b] as Array[String]), "missing lists each required file once, and no file that does not exist")
	STOCK.phase = "cover"
	STOCK.fetch(a)
	_check(STOCK.missing([a, b]) == ([b] as Array[String]), "a file taken in is no longer missing")
	_check(STOCK.blocking()["loads"] == 1 and STOCK.blocking(true)["loads"] == 0, "a load under the cover is counted, and not as the fight's")
	STOCK.phase = "battle"
	STOCK.fetch(b)
	STOCK.fetch(b)
	var live := STOCK.blocking(true)
	_check(live["loads"] == 1 and live["usec"] > 0 and live["max_usec"] == live["usec"], "a load in the fight is counted and timed once; a hit is neither (%s)" % str(live))
	var row: Dictionary = STOCK.blocking_log[-1]
	_check(row["path"] == b and row["kind"] == "load" and row["phase"] == "battle", "its row names the file, the kind and the phase")
	STOCK.set_active_factions(["sunward"])
	STOCK.add_active_factions(["deathless", "sunward"])
	_check(STOCK.active_factions() == ["sunward", "eclipse"], "a faction that joins is protected beside the ones there, by its game id")
	STOCK.clear_static()
	_check(STOCK.blocking()["loads"] == 0 and STOCK.blocking_log.is_empty() and STOCK.phase == "boot", "clear_static drops the counters")


# ---------------------------------------------------------------- 7. the lens
func _test_lens() -> void:
	var lens := LENS.new()
	lens.warm()
	_check(not lens.warm_pending() and not lens.enabled, "without a rendering device nothing is armed")
	lens._arm_warm(true)
	_check(lens.enabled and lens.warm_pending(), "armed, the effect is on for the next drawn frame")
	lens.set_lenses(Vector4.ZERO, 0.0, Vector4.ZERO)
	_check(lens.enabled, "a battle's lens reset does not cancel it")
	lens._arm_warm(false)
	_check(not lens.enabled and not lens.warm_pending(), "done, the effect is off again")
	lens._arm_warm(true)
	lens.set_lenses(Vector4.ZERO, 0.0, Vector4(0.5, 0.5, 0.1, 0.2))
	lens._arm_warm(false)
	_check(lens.enabled, "a shockwave that came up meanwhile keeps it on")
	for size in [Vector2i(1920, 1080), Vector2i(64, 32)]:
		var l := LENS.warm_lens(size)
		_check(l.z * size.y >= 2.0 and l.z * size.y <= 8.0 and is_zero_approx(1.0 - l.w), "at %s the warm dispatch covers a few pixels and bends none" % size)


# ---------------------------------------------------------------- 6. shield paths, 8. scorch
func _new_fx() -> FX:
	var fx: FX = FX.new()
	_world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": _cam, "quality": "max", "shake": 0.0, "seed": 4174, "director": false})
	fx.warmup_batch = 0
	return fx


func _test_shield_paths_and_scorch() -> void:
	var bank: Dictionary = BUILD_ASSETS.collect_production_shaders()
	var fx := _new_fx()
	var paths := {"additive hit card": COMBAT_VFX.material(fx, "shield_impact_ripple"), "additive break card": COMBAT_VFX.material(fx, "shield_break_shatter"),
		"alpha cage": CAGE.material(fx, 0), "fitted skin": CAGE.fitted_material(fx, 0), "refraction": CAGE.refract_material(fx, 0)}
	for label in paths:
		_check(bank.has((paths[label] as ShaderMaterial).shader.code), "%s: its shader is in the bank" % label)
	for quiet in [false, true]:
		var holder := Node3D.new()
		_world.add_child(holder)
		_check(COMBAT_VFX.warm_patch(fx, holder, ["sunward"], [], quiet) == 2 and holder.get_child_count() == 2, "both shield cards draw on the curved patch (quiet %s)" % quiet)
		for mi: MeshInstance3D in holder.get_children():
			var m := mi.material_override as ShaderMaterial
			_check(mi.mesh == COMBAT_VFX.surface_patch_mesh(fx) and (mi.mesh as QuadMesh).subdivide_width == 6 and m.get_shader_parameter("surface_mode") == 1.0
				and float(m.get_shader_parameter("max_extent")) > 0.0, "with the hit's own mesh and surface mode")
			_check(not quiet or (m.get_shader_parameter("intensity") == 0.0 and m.get_shader_parameter("opacity") == 0.0
				and m.get_shader_parameter("min_pixels") == 0.0), "in a fight it has no light, opacity or least size")
		holder.free()
	var bare := Node3D.new()
	_world.add_child(bare)
	_check(COMBAT_VFX.warm_patch(fx, bare, ["eclipse"], []) == 0, "a faction without shields draws none")
	bare.free()
	# the scorch layer, kept apart from what production needs
	_check(FX_LAYERS.mod("scorch") == null, "the scorch layer is off by default")
	var scorch = load("res://fx/layers/scorch.gd")
	for pair in [["hole", FX.SH.HOLE, scorch.patch_fx(FX.SH.HOLE)], ["torn rim", FX.DEATH.SLAG, scorch.slag(FX.DEATH.SLAG)]]:
		_check(bank.has(pair[1]) and pair[2] != pair[1] and not bank.has(pair[2]), "%s: the bank has the shipped shader and not the scorch layer's" % pair[0])
	for label in bank.values():
		if str(label).contains("scorch"):
			_check(false, "a scorch label reached the bank: " + str(label))
	fx.release(false)
	fx.free()


# ---------------------------------------------------------------- 3 to 5. signatures and arrivals
func _mesh() -> ArrayMesh:
	var box := BoxMesh.new()
	box.size = Vector3(12.0, 2.2, 4.4)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	return mesh


func _ship(fx: FX, id: String, faction: String, mesh: ArrayMesh, guns: Array) -> SHIP:
	var body := Node3D.new()
	_world.add_child(body)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	body.add_child(mi)
	var hull := HULL.new()
	hull.code = "H4174"
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "shielded": false, "cut_on_arrival": false,
		"hull_analysis": {"analysis": hull, "meshes": [mi]}, "weapons": guns})
	return fx.ships[id]


func _arrive(fx: FX, s: SHIP) -> Dictionary:
	var before: Dictionary = fx.post_cover.duplicate(true)
	var most := 0
	var shown := 0
	fx.warm_arrival(s)
	while fx.arrivals_pending():
		var tmp := fx.get_node_or_null("fx_warm_arrival")
		if tmp != null:
			most = maxi(most, tmp.get_child_count())
			shown += _visible_cards(tmp)
		await process_frame
	var out := {"most": most, "shown": shown}
	for key in fx.post_cover:
		if fx.post_cover[key] is int and key != "max_slice_usec":
			out[key] = int(fx.post_cover[key]) - int(before.get(key, 0))
	return out


# Effect stand-ins that could be seen: a quad with light or size. (Hull meshes are drawn at a thousandth.)
func _visible_cards(tmp: Node) -> int:
	var n := 0
	for mi in tmp.get_children():
		if mi is MeshInstance3D and mi.mesh is QuadMesh:
			var m := mi.material_override as ShaderMaterial
			if float(m.get_shader_parameter("intensity")) != 0.0 or float(m.get_shader_parameter("opacity")) != 0.0:
				n += 1
	return n


func _test_arrivals() -> void:
	var fx := _new_fx()
	var mesh := _mesh()
	var home := _ship(fx, "s1", "sunward", mesh, [{"kind": "battery", "id": "battery"}])
	await fx.warmup(_cam, 0)
	_check(fx.warmed and STOCK.phase == "battle" and SKEEP.phase == "battle", "after the cover the stock and the bank say battle")
	_check(fx.stage_warm.last.get("undrained", -1) == 0, "the cover left no required atlas out (%s)" % str(fx.stage_warm.last.get("undrained")))
	_check(fx.dstate.has("surface_patch_mesh"), "the warm-up built the curved shield patch")

	# 3. signatures
	var mi: MeshInstance3D = home.meshes[0]
	var sig := fx._warm_draw_sig(home, mi)
	_check(fx._warm_seen.has(sig), "the cover's hull is known by its signature")
	var paint := (mesh.surface_get_material(0) as StandardMaterial3D).duplicate() as StandardMaterial3D
	paint.albedo_color = Color(0.2, 0.4, 0.6)
	mi.set_surface_override_material(0, paint)
	_check(fx._warm_draw_sig(home, mi) == sig, "a recoloured copy of its paint is the same draw")
	mi.set_surface_override_material(0, fx.hull_damage_template(mesh.surface_get_material(0), home.hull.L, false))
	_check(fx._warm_draw_sig(home, mi) == sig, "its damage paint answers for the paint it was made from")
	var seen := {sig: true}
	paint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mi.set_surface_override_material(0, paint)
	seen[fx._warm_draw_sig(home, mi)] = true
	paint.disable_fog = true
	seen[fx._warm_draw_sig(home, mi)] = true
	var flat := ShaderMaterial.new()
	flat.shader = SKEEP.of("shader_type spatial;\nvoid fragment() { ALBEDO = vec3(0.1); }\n")
	mi.set_surface_override_material(0, flat)
	seen[fx._warm_draw_sig(home, mi)] = true
	mi.set_surface_override_material(0, null)
	mi.material_overlay = flat
	seen[fx._warm_draw_sig(home, mi)] = true
	mi.material_overlay = null
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	seen[fx._warm_draw_sig(home, mi)] = true
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_check(seen.size() == 6, "alpha, fog policy, a custom shader, an overlay and the shadow pass each make a new draw (%d of 6)" % seen.size())
	var lines := ArrayMesh.new()
	lines.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, mesh.surface_get_arrays(0))
	var strip := MeshInstance3D.new()
	strip.mesh = lines
	_check(fx._warm_draw_sig(home, strip).contains(".%d." % Mesh.PRIMITIVE_LINES), "the draw mode is in it")
	strip.free()
	_check(fx._warm_draw_sig(home, mi) == sig, "and the hull as it was is known again")

	# 4a. the same ship again: nothing to do
	HULL.start_late_watch()
	var twin := _ship(fx, "s2", "sunward", mesh, [{"kind": "battery", "id": "battery"}])
	var known: Dictionary = await _arrive(fx, twin)
	_check(known.get("arrivals", 0) == 0 and known.get("arrivals_known", 0) == 1 and known["most"] == 0, "a reinforcement the battle knows draws nothing (%s)" % str(known))

	# 4b. a known mesh in a paint the cover never saw: only its hull
	var glassy := _ship(fx, "s3", "sunward", mesh, [])
	var alpha := StandardMaterial3D.new()
	alpha.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	(glassy.meshes[0] as MeshInstance3D).set_surface_override_material(0, alpha)
	var repaint: Dictionary = await _arrive(fx, glassy)
	_check(repaint.get("meshes", 0) == 1 and repaint.get("steps", 0) == 3, "a known mesh in a new paint kind is painted and drawn, and nothing else (%s)" % str(repaint))

	# 4c. a new faction whose hull draws are all known: its files, rounds, cards and effects still warm
	var boss := _ship(fx, "b1", "meridian", mesh, [{"kind": "lance", "id": "lance"}])
	for m: MeshInstance3D in boss.meshes:
		fx._warm_seen[fx._warm_draw_sig(boss, m)] = m.mesh.get_instance_id()
	_check(not "meridian" in STOCK.resident_factions(), "the boss's faction has nothing in the stock yet")
	var rng: int = fx.rng.state
	var late := HULL.late_shader_count()
	var came: Dictionary = await _arrive(fx, boss)
	_check(came.get("meshes", 0) == 0 and came.get("steps", 0) > 4 and came["most"] > 4, "known meshes do not hide a new faction (%s)" % str(came))
	_check(fx._missing_atlases(["meridian"]).is_empty() and "meridian" in STOCK.resident_factions() and "meridian" in STOCK.active_factions(),
		"its atlases are in, and protected")
	var kits: Array = FX.WEAP.munition_kits().get("meridian", [])
	_check(not kits.is_empty() and kits.all(func(k): return fx.dstate.has(FX.WEAP.munition_key("meridian", k))), "its munition bodies are loaded (%s)" % str(kits))
	_check(fx.stage_warm.factions.has("meridian") and fx.stage_warm.cards.has(FX.PILOT.ramp_sig("meridian")), "the stage notes its faction and its death cards")
	_check(came.get("slices", 0) > 1, "the work is spread over frames (%d slices, longest %d us)" % [came.get("slices", 0), fx.post_cover["max_slice_usec"]])
	_check(came["shown"] == 0, "no effect stand-in has light or opacity")
	_check(fx.rng.state == rng, "fx.rng is where it was")
	_check(HULL.late_watch and HULL.late_shader_count() == late, "the late watch is on again and saw no unplanned shader")
	_check(STOCK.phase == "battle" and SKEEP.phase == "battle", "and the phase is battle again")
	await process_frame
	_check(fx.get_node_or_null("fx_warm_arrival") == null, "the stand-ins are gone")
	var again: Dictionary = await _arrive(fx, boss)
	_check(again.get("arrivals", 0) == 0, "its second ship costs nothing (%s)" % str(again))

	# 4d. the report: what the fight paid after the cover
	var report := fx.post_cover_report()
	_check(report["arrivals"] == 2 and report["arrivals_known"] == 2 and report["slices"] >= came["slices"] and report["usec"] > 0
		and report["timeouts"] == 0 and report["grain_readbacks"] == 0, "the report has the work done after the cover (%s)" % str(report))
	var asked := report["blocking_loads"] as int
	STOCK.fetch("res://fx/atlases/death/death_vfx_no_such.png")
	_check(fx.post_cover_report()["blocking_loads"] == asked, "a file that does not exist is no stall")

	fx.cover_warm_done()
	_check(fx.post_cover_report()["arrivals"] == 0, "the cover's drop starts the count")
	fx._count_post("arrivals")
	fx.prep_running = true
	fx._cover_over()
	fx.prep_running = false
	fx._cover_over()
	_check(fx.post_cover_report()["arrivals"] == 1, "hull prep that ends after the drop does not start it again")

	# 5a. evicted, then a reinforcement: read again although the stage knows the faction
	STOCK.set_active_factions(["sunward"])
	var dropped := STOCK._evict_bucket("meridian")
	_check(dropped > 0 and not fx._missing_atlases(["meridian"]).is_empty(), "the stock lets the faction go (%d files)" % dropped)
	var third := _ship(fx, "b2", "meridian", mesh, [{"kind": "lance", "id": "lance"}])
	for m: MeshInstance3D in third.meshes:
		fx._warm_seen[fx._warm_draw_sig(third, m)] = m.mesh.get_instance_id()
	var back: Dictionary = await _arrive(fx, third)
	_check(back.get("arrivals", 0) == 1 and fx._missing_atlases(["meridian"]).is_empty() and "meridian" in STOCK.active_factions(),
		"its next reinforcement reads them back, protected (%s)" % str(back))

	# 5b. evicted between battles: the next cover's plan has the faction as new
	_check(FX.STAGE_WARM.nothing_new(fx.stage_warm_plan()), "a known roster with its files in has nothing new")
	STOCK.set_active_factions(["sunward"])
	STOCK._evict_bucket("meridian")
	var plan: Dictionary = fx.stage_warm_plan()
	_check(plan["factions"] == ["meridian"] and not FX.STAGE_WARM.nothing_new(plan), "a known faction whose files were dropped is new to the next cover (%s)" % str(plan["factions"]))
	await fx.warmup_delta(_cam, plan, 0)
	_check(fx._missing_atlases(["meridian"]).is_empty() and fx.stage_warm.last["undrained"] == 0 and STOCK.phase == "battle", "which brings them back under it")

	await _test_many_parts(fx, mesh)
	_test_crossing()
	await _test_late_file(fx, mesh)
	_test_miss_count(fx)

	# 4e. the encounter ends mid arrival
	var lost := _ship(fx, "e1", "eclipse", mesh, [{"kind": "lance", "id": "nlance"}])
	fx.warm_arrival(lost)
	_check(fx.arrivals_pending(), "an arrival is under way")
	fx.reset_encounter()
	_check(not fx.arrivals_pending() and STOCK.phase == "cover", "the encounter's end drops it")
	for i in 4:
		await process_frame
	_check(fx.get_node_or_null("fx_warm_arrival") == null and not fx.stage_warm.factions.has("eclipse") and STOCK.phase == "cover",
		"its stand-ins are freed, it is not noted as warm, and the next cover's phase stands")
	HULL.pause_late_watch()
	HULL.reset_late()
	fx.release(false)
	fx.free()


# ---------------------------------------------------------------- PR 4177 review round 1
func _test_many_parts(fx: FX, mesh: ArrayMesh) -> void:
	var big := _ship(fx, "m1", "sunward", mesh, [{"kind": "battery", "id": "battery"}])
	for i in 256:
		var part := MeshInstance3D.new()
		part.mesh = mesh
		(big.meshes[0] as MeshInstance3D).get_parent().add_child(part)
		big.meshes.append(part)
	fx.stage_warm.note(fx.stage_warm_plan())   # a hull the stage knows: the scan alone is left
	fx.post_cover["max_slice_usec"] = 0
	var known: Dictionary = await _arrive(fx, big)
	var longest := int(fx.post_cover["max_slice_usec"])
	_check(known.get("arrivals_known", 0) == 1 and known.get("slices", 0) > 1 and longest < int(known["usec"]),
		"looking over 257 known parts is spread over frames (%d slices, longest %d of %d us)" % [known.get("slices", 0), longest, known["usec"]])
	# and whatever the machine's speed: with the slice used up at once, every part is its own
	fx.arrival_budget_us = 1
	big.meshes.resize(12)
	fx.stage_warm.note(fx.stage_warm_plan())
	var slow: Dictionary = await _arrive(fx, big)
	_check(slow.get("slices", 0) >= 12, "the scan asks for its turn at every part (%d slices for 12)" % slow.get("slices", 0))
	# the takers share one slice: with it gone on the first, the others wait for the next frame
	var taken: Array = []
	fx._body_status = func(_p): return ResourceLoader.THREAD_LOAD_LOADED
	fx._body_take = func(p): taken.append(p); return null
	fx._arrival_bodies.assign(["res://one.glb", "res://two.glb"])
	var book := FX.LW_BOOK._pending.duplicate()
	FX.LW_BOOK._pending.assign(["res://fx/atlases/no_such_4174.png"])
	var clock := {"t0": Time.get_ticks_usec() - 10}
	fx._arrival_collect(clock, [])
	_check(FX.LW_BOOK._pending.size() == 1 and taken.is_empty(), "a used up slice leaves the weapon atlases and the munition files for the next frame")
	FX.LW_BOOK._pending.assign(book)
	fx.arrival_budget_us = FX.ARRIVAL_BUDGET_US
	fx._arrival_collect({"t0": Time.get_ticks_usec()}, [])
	_check(not taken.is_empty(), "and a fresh one takes them in")
	fx._arrival_bodies.clear()
	fx._arrival_held.clear()


# The deadline may pass between any two looks at the clock: the weapon atlases' taker must never be handed the 0 that means
# "no limit", which takes every file at once.
func _test_crossing() -> void:
	var book := FX.LW_BOOK._pending.duplicate()
	for looks in 4:
		var fx := CrossingFx.new()
		fx.looks = looks
		FX.LW_BOOK._pending.assign(["res://fx/atlases/no_such_4174_a.png", "res://fx/atlases/no_such_4174_b.png", "res://fx/atlases/no_such_4174_c.png"])
		fx._arrival_collect({}, [])
		var took := 3 - FX.LW_BOOK._pending.size()
		_check(took == (1 if looks >= 2 else 0), "a slice that crosses its end after %d looks takes %d of 3 weapon atlases" % [looks, took])
		fx.free()
	FX.LW_BOOK._pending.assign(book)


func _test_late_file(fx: FX, mesh: ArrayMesh) -> void:
	var loading := [true]
	var taken: Array = []
	var stuck := "res://stuck_4174.glb"
	fx._body_status = func(_p): return ResourceLoader.THREAD_LOAD_IN_PROGRESS if loading[0] else ResourceLoader.THREAD_LOAD_LOADED
	fx._body_take = func(p): taken.append([p, loading[0]]); return null
	fx._arrival_bodies.assign([stuck])
	fx.arrival_file_wait_ms = 50
	var s := _ship(fx, "l1", "eclipse", mesh, [{"kind": "lance", "id": "nlance"}])
	var came: Dictionary = await _arrive(fx, s)
	fx.arrival_file_wait_ms = FX.ARRIVAL_FILE_WAIT_MS
	_check(came.get("timeouts", 0) == 1 and taken.is_empty(), "the wait runs out on a file still loading, and it is not taken (%s)" % str(came))
	_check(FX._stray_bodies == ([stuck] as Array[String]) and fx._arrival_bodies.is_empty() and not fx.stage_warm.factions.has("eclipse"),
		"it is left to its thread, and the faction is not noted as warm")
	for i in 3:
		fx.step(0.016)
	_check(taken.is_empty(), "the fight goes on without it while it loads")
	loading[0] = false
	fx.step(0.016)
	fx.step(0.016)
	_check(taken == [[stuck, false]] and FX._stray_bodies.is_empty() and fx._arrival_held.size() == 1, "once it is done the next step takes it back, once, and keeps it")
	# an ended encounter does not wait for one either
	loading[0] = true
	taken.clear()
	fx._arrival_bodies.assign([stuck])
	fx._end_arrivals()
	_check(taken.is_empty() and FX._stray_bodies.size() == 1 and fx._arrival_held.is_empty(), "nor does the end of an encounter")
	loading[0] = false
	fx.step(0.016)
	_check(taken.size() == 1 and FX._stray_bodies.is_empty(), "a later step takes it back")
	fx._arrival_held.clear()
	fx._body_status = Callable(ResourceLoader, "load_threaded_get_status")
	fx._body_take = Callable(ResourceLoader, "load_threaded_get")


func _test_miss_count(fx: FX) -> void:
	var before := int(fx.post_cover_report()["bank_misses"])
	SKEEP.set_bank_enabled(false)
	for i in SKEEP.MISS_LOG_MAX + 44:
		SKEEP.of("shader_type spatial;\n// miss %d\n" % i)
	SKEEP.set_bank_enabled(true)
	var counted := int(fx.post_cover_report()["bank_misses"]) - before
	_check(SKEEP.misses.size() == SKEEP.MISS_LOG_MAX and counted == SKEEP.MISS_LOG_MAX + 44,
		"the report counts every miss past the log's %d rows (%d)" % [SKEEP.MISS_LOG_MAX, counted])
