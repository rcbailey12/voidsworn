extends SceneTree

# Issue 4106 (Wave 5B): regression tests for bounded, session-persistent, faction-scoped
# FX atlas residency, threaded prefetch/fetch, warmup_delta reinforcements, sliced async
# warmup, encounter-state cleanup, and StaticCaches shutdown release.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")
const DEATH_VFX := preload("res://fx/fx_death_vfx.gd")
const LW_BOOK := preload("res://fx/layers/book.gd")
const CORE_MOD := preload("res://fx/layers/core.gd")
const DEBRIS_MOD := preload("res://fx/layers/debris.gd")
const PILOT_MOD := preload("res://fx/layers/pilot.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

class StrStageNode extends Node:
	var stage_mode := "yes"
	var gfx: Node = null

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "fx_atlas_residency_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok:
		failures += 1


func _add_box_ship(holder: Node3D, fx_node, id: String, faction: String, at: Vector3,
		loadout: Array, shielded := true) -> void:
	var body := Node3D.new()
	holder.add_child(body)
	body.position = at
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(12.0, 2.2, 4.4)
	box.subdivide_width = 6
	box.subdivide_depth = 3
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	mi.mesh = mesh
	body.add_child(mi)
	var hull := HULL.new()
	hull.code = id
	var weapons: Array = []
	for row in loadout:
		weapons.append({"kind": row[0], "id": row[1]})
	var info := {
		"faction": faction,
		"cls": "Cruiser",
		"shielded": shielded,
		"cut_on_arrival": false,
		"hull_analysis": {"analysis": hull, "meshes": [mi]},
	}
	if not weapons.is_empty():
		info["weapons"] = weapons
	fx_node.add_ship(id, body, info)


func _lw_cached_paths(fx_node) -> Array:
	var cache: Dictionary = fx_node.dstate.get("weapon_atlases", {})
	var out: Array = []
	for path in cache.keys():
		var s := str(path)
		if s.begins_with(LW_BOOK.DIR + "lw_") and cache[path] is Texture2D:
			out.append(s)
	out.sort()
	return out


# Issue 4602: the stock death pictures no live effect draws: 27 band atlases less the 8 still in use, and 9 rebaked flashes.
func _unused_death_paths() -> Array:
	var out: Array = []
	for ch in ["color", "flow", "thickness"]:
		for band in ["small", "cruiser", "capital"]:
			out.append("res://fx/atlases/rebake/s0/death/%s/flash_%s.png" % [band, ch])
			for kind in ["flash", "vent", "cool"]:
				var burst: bool = band == "small" and kind != "vent"
				var metal_jet: bool = band == "cruiser" and kind == "vent" and ch != "flow"
				if not burst and not metal_jet:
					out.append("res://fx/atlases/death/%s/%s_%s.png" % [band, kind, ch])
	return out


func _retired_core_paths(cache: Dictionary) -> Array:
	return cache.keys().filter(func(p) -> bool: return str(p).contains("/atlases/cores/"))


func _new_fx(world: Node3D, cam: Camera3D, batch := 0):
	HULL.pause_late_watch()
	HULL.reset_late()
	var fx_node = FX.new()
	world.add_child(fx_node)
	fx_node.manual = true
	fx_node.setup({"camera": cam, "quality": "max", "shake": 0.0, "seed": 4106, "director": false})
	fx_node.warmup_batch = batch
	return fx_node


func _test_prefetch_and_fetch_roundtrip() -> void:
	STATIC_CACHES.clear_all()
	_check(ATLAS_STOCK.cached_count() == 0 and ATLAS_STOCK.pending_count() == 0,
		"stock starts empty after StaticCaches.clear_all")
	_check(ATLAS_STOCK.normalize_path("res://fx/atlases//death/small/flash_color.png") == "res://fx/atlases/death/small/flash_color.png",
		"normalize_path collapses redundant slashes")
	var valid_p := "res://fx/atlases/death/small/flash_color.png"
	var missing_p := "res://fx/atlases/does_not_exist_4106.png"
	var asked := ATLAS_STOCK.prefetch_paths([valid_p, missing_p], ATLAS_STOCK.COMMON_BUCKET)
	_check(asked == 1 and ATLAS_STOCK.is_pending(valid_p) and not ATLAS_STOCK.is_pending(missing_p),
		"prefetch_paths queues existing path and ignores missing path")
	var t1 := ATLAS_STOCK.fetch(valid_p, ATLAS_STOCK.COMMON_BUCKET)
	_check(t1 is Texture2D and not ATLAS_STOCK.is_pending(valid_p) and ATLAS_STOCK.has_cached(valid_p),
		"fetch completes prefetched path and caches Texture2D")
	var st_before := ATLAS_STOCK.stats()
	var t2 := ATLAS_STOCK.fetch(valid_p, ATLAS_STOCK.COMMON_BUCKET)
	var st_after := ATLAS_STOCK.stats()
	_check(t1 == t2 and int(st_after.get("hits", 0)) == int(st_before.get("hits", 0)) + 1
		and int(st_after.get("loads", 0)) == int(st_before.get("loads", 0)),
		"repeat fetch returns identical Texture2D from stock without reloading")
	_check(ATLAS_STOCK.fetch(missing_p, ATLAS_STOCK.COMMON_BUCKET) == null,
		"fetch on missing path returns null cleanly")


func _test_residency_across_teardown(world: Node3D, cam: Camera3D) -> void:
	STATIC_CACHES.clear_all()
	ATLAS_STOCK.reset_stats()

	var h1 := Node3D.new()
	world.add_child(h1)
	var fx1 = _new_fx(world, cam, 0)
	_add_box_ship(h1, fx1, "s1", "sunward", Vector3(-20.0, 0.0, 0.0), [["battery", "battery"], ["torp", "torp"]], true)
	_add_box_ship(h1, fx1, "c1", "hullbreakers", Vector3(20.0, 0.0, 0.0), [["torp", "htorp"], ["battery", "autocannon"]], false)
	var t_b1 := Time.get_ticks_usec()
	await fx1.warmup(cam, 0)
	var b1_ms := float(Time.get_ticks_usec() - t_b1) / 1000.0

	var cached_b1 := ATLAS_STOCK.cached_count()
	var st_b1 := ATLAS_STOCK.stats()
	var loads_b1 := int(st_b1.get("loads", 0)) + int(st_b1.get("threaded_collects", 0))
	var facs_b1 := ATLAS_STOCK.resident_factions()
	_check(fx1.warmed and cached_b1 > 40 and loads_b1 > 40,
		"battle 1 warmup populates FX atlas stock (%d cached, %d loads, %.1f ms)" % [cached_b1, loads_b1, b1_ms])
	_check("sunward" in facs_b1 and "hullbreakers" in facs_b1,
		"battle 1 tags active faction buckets in stock")

	var sample_paths := [
		DEATH_VFX.tex_path("death_hullbreaker_core", "color"),
		DEATH_VFX.tex_path("death_sunward_core", "color"),
		"res://fx/atlases/rebake/s0/weapons/impact/flash_color.png",
		"res://fx/atlases/death_vfx/damage_vent/damage_vent_color.png",
		"res://fx/atlases/death/cruiser/vent_color.png",
		"res://fx/atlases/weapons/lw_muzzle_embers_macro/lw_muzzle_embers_macro_color.png",
		COMBAT_VFX.atlas_path("shield_impact_ripple", "color"),
		CAGE.map_path(0, "field"),
		CAGE.map_path(2, "wave"),
	]
	var refs_b1 := {}
	for p in sample_paths:
		_check(ATLAS_STOCK.has_cached(p), "battle 1 stock cached sample atlas: %s" % p.get_file())
		refs_b1[p] = ATLAS_STOCK.fetch(p, ATLAS_STOCK.COMMON_BUCKET)
	# Issue 4602: a warmed battle holds none of the stock death pictures that no live effect draws.
	var unused := _unused_death_paths()
	var held := unused.filter(func(p: String) -> bool: return ATLAS_STOCK.has_cached(p))
	_check(unused.size() == 28 and held.is_empty(),
		"battle 1 keeps all %d unused stock death atlases on disk (held: %s)" % [unused.size(), str(held)])

	# Issue 4149: a battle loads the shield maps of the factions in it, and no others.
	for fi in CAGE.FACTIONS.size():
		for map: String in CAGE.MAPS:
			_check(ATLAS_STOCK.has_cached(CAGE.map_path(fi, map)) == (CAGE.FACTIONS[fi] in ["sunward", "hullbreakers"]),
				"battle 1 shield %s map for %s is %s" % [map, CAGE.FACTIONS[fi], "resident" if CAGE.FACTIONS[fi] in ["sunward", "hullbreakers"] else "left on disk"])

	# Tear down battle 1 (dstate.clear()). Stock must stay resident.
	fx1.release(false)
	fx1.free()
	h1.free()
	_check(ATLAS_STOCK.cached_count() == cached_b1,
		"fx.release() / dstate.clear() preserves FX atlas residency (%d kept)" % ATLAS_STOCK.cached_count())

	# Battle 2 with the same roster must hit O(1) stock with zero new loads.
	var st_pre_b2 := ATLAS_STOCK.stats()
	var h2 := Node3D.new()
	world.add_child(h2)
	var fx2 = _new_fx(world, cam, 0)
	_add_box_ship(h2, fx2, "s2", "sunward", Vector3(-20.0, 0.0, 0.0), [["battery", "battery"], ["torp", "torp"]], true)
	_add_box_ship(h2, fx2, "c2", "hullbreakers", Vector3(20.0, 0.0, 0.0), [["torp", "htorp"], ["battery", "autocannon"]], false)
	var t_b2 := Time.get_ticks_usec()
	await fx2.warmup(cam, 0)
	var b2_ms := float(Time.get_ticks_usec() - t_b2) / 1000.0
	var st_post_b2 := ATLAS_STOCK.stats()
	var new_loads := (int(st_post_b2.get("loads", 0)) - int(st_pre_b2.get("loads", 0))) \
		+ (int(st_post_b2.get("threaded_collects", 0)) - int(st_pre_b2.get("threaded_collects", 0)))
	var new_hits := int(st_post_b2.get("hits", 0)) - int(st_pre_b2.get("hits", 0))
	_check(fx2.warmed and new_loads == 0 and new_hits >= cached_b1,
		"battle 2 hits persistent stock with zero new loads (loads=%d, hits=%d, %.1f ms vs cold %.1f ms)" % [new_loads, new_hits, b2_ms, b1_ms])
	_check(fx2.late_shader_count() == 0, "battle 2 warmup incurs zero late shader compiles")
	var same_instances := true
	for p in sample_paths:
		if ATLAS_STOCK.fetch(p, ATLAS_STOCK.COMMON_BUCKET) != refs_b1[p]:
			same_instances = false
	_check(same_instances, "battle 2 reuses exact Texture2D instances from battle 1")
	var lw_b2: Dictionary = fx2.dstate.get("weapon_atlases", {})
	var macro_p := "res://fx/atlases/weapons/lw_muzzle_embers_macro/lw_muzzle_embers_macro_color.png"
	_check(lw_b2.get(macro_p) == refs_b1[macro_p],
		"battle 2 weapon_atlases binds exact stock Texture2D instance")

	fx2.release(false)
	fx2.free()
	h2.free()


func _test_faction_and_loadout_scoping(world: Node3D, cam: Camera3D) -> void:
	STATIC_CACHES.clear_all()
	var h_sh := Node3D.new()
	world.add_child(h_sh)
	var fx_sh = _new_fx(world, cam, 0)
	_add_box_ship(h_sh, fx_sh, "s3", "sunward", Vector3(-20.0, 0.0, 0.0), [["battery", "battery"], ["torp", "torp"]], true)
	_add_box_ship(h_sh, fx_sh, "c3", "hullbreakers", Vector3(20.0, 0.0, 0.0), [["torp", "htorp"], ["battery", "autocannon"]], false)
	await fx_sh.warmup(cam, 0)

	var core_atlases: Dictionary = fx_sh.dstate.get("core_atlases", {})
	var death_vfx_atlases: Dictionary = fx_sh.dstate.get("death_vfx_atlases", {})
	var lw_atlases: Dictionary = fx_sh.dstate.get("weapon_atlases", {})
	_check(core_atlases.has(DEATH_VFX.tex_path("death_hullbreaker_core", "color"))
		and core_atlases.has(DEATH_VFX.tex_path("death_sunward_core", "color")),
		"sunward+hullbreakers battle warms the Stage 2 sheets its hits draw")
	_check(not core_atlases.has(DEATH_VFX.tex_path("death_eclipse_void", "color"))
		and not core_atlases.has(DEATH_VFX.tex_path("death_glasswright_shatter", "color"))
		and not core_atlases.has("res://fx/atlases/layer_pilots/lw_core_glasswright_death/lw_core_glasswright_death_color.png"),
		"sunward+hullbreakers battle skips absent eclipse and glasswright cores")
	_check(_retired_core_paths(core_atlases).is_empty(), "sunward+hullbreakers battle binds no retired 1024 px core sheet")
	_check(death_vfx_atlases.has(DEATH_VFX.tex_path("death_sunward_core", "color"))
		and death_vfx_atlases.has(DEATH_VFX.tex_path("death_hullbreaker_core", "color"))
		and not death_vfx_atlases.has(DEATH_VFX.tex_path("death_chorus_rupture", "color"))
		and not death_vfx_atlases.has(DEATH_VFX.tex_path("death_eclipse_void", "color"))
		and not death_vfx_atlases.has(DEATH_VFX.tex_path("death_glasswright_shatter", "color"))
		and not death_vfx_atlases.has(DEATH_VFX.tex_path("death_meridian_arc_blast", "color")),
		"sunward+hullbreakers battle loads only active death_vfx factions")
	_check(not ATLAS_STOCK.has_cached("res://fx/atlases/death/chorus/tissue_tear_color.png")
		and not ATLAS_STOCK.has_cached("res://fx/atlases/death/chorus/ichor_jet_color.png"),
		"non-chorus battle skips chorus rupture atlases")
	_check(lw_atlases.has("res://fx/atlases/weapons/lw_muzzle_embers_macro/lw_muzzle_embers_macro_color.png")
		and lw_atlases.has("res://fx/atlases/weapons/lw_impact_threads_rockets/lw_impact_threads_rockets_color.png")
		and not lw_atlases.has("res://fx/atlases/weapons/lw_muzzle_tongue_macro/lw_muzzle_tongue_macro_color.png")
		and not lw_atlases.has("res://fx/atlases/weapons/lw_trail_exhaust_rockets/lw_trail_exhaust_rockets_color.png")
		and not lw_atlases.has("res://fx/atlases/weapons/lw_body_core_star/lw_body_core_star_color.png")
		and not lw_atlases.has("res://fx/atlases/weapons/lw_impact_gauss_jet/lw_impact_gauss_jet_color.png"),
		"initial warmup scopes lw_* weapon atlases to active roster factions and skips retired and absent kinds")

	# Issue 4106 R2 (Blocker 3): weapon-only refit delta (0 new factions) must NOT fall back to warming all 6 factions.
	_check(CORE_MOD.warm_paths_for([], true).is_empty()
		and DEBRIS_MOD.warm_paths_for([], true).is_empty()
		and PILOT_MOD.warm_paths_for(fx_sh, [], true).is_empty()
		and not CORE_MOD.warm_paths_for([], false).is_empty()
		and not DEBRIS_MOD.warm_paths_for([], false).is_empty(),
		"scoped empty faction set returns empty paths while unscoped empty keeps gallery fallback")
	await fx_sh.warmup_delta(cam, {"factions": [], "loadout": [["sunward", "lance", "lance"]]}, 0)
	var lw_refit: Dictionary = fx_sh.dstate.get("weapon_atlases", {})
	var facs_after_refit := ATLAS_STOCK.resident_factions()
	_check(lw_refit.has("res://fx/atlases/weapons/lw_muzzle_core_lance/lw_muzzle_core_lance_color.png")
		and lw_refit.has("res://fx/atlases/weapons/lw_impact_threads_lance/lw_impact_threads_lance_color.png"),
		"weapon-only warmup_delta warms requested refit weapon atlases")
	_check(not ATLAS_STOCK.has_cached("res://fx/atlases/layer_pilots/lw_core_glasswright_death/lw_core_glasswright_death_color.png")
		and not ATLAS_STOCK.has_cached("res://fx/atlases/death/chorus/tissue_tear_color.png")
		and not ATLAS_STOCK.has_cached("res://fx/atlases/death/chorus/ichor_jet_color.png")
		and not ATLAS_STOCK.has_cached(DEATH_VFX.tex_path("death_chorus_rupture", "color"))
		and not ATLAS_STOCK.has_cached(DEATH_VFX.tex_path("death_eclipse_void", "color"))
		and not ATLAS_STOCK.has_cached(DEATH_VFX.tex_path("death_glasswright_shatter", "color"))
		and not ATLAS_STOCK.has_cached(DEATH_VFX.tex_path("death_meridian_arc_blast", "color"))
		and facs_after_refit.size() == 2 and "sunward" in facs_after_refit and "hullbreakers" in facs_after_refit,
		"weapon-only warmup_delta does not load unrelated faction atlases or touch extra faction buckets")

	# Reinforcement arrival via warmup_delta must seamlessly warm newly arriving factions.
	await fx_sh.warmup_delta(cam, {"factions": ["chorus", "glasswrights"], "loadout": [["glasswrights", "torp", "startorp"]]}, 0)
	var dv_after: Dictionary = fx_sh.dstate.get("death_vfx_atlases", {})
	var lw_after: Dictionary = fx_sh.dstate.get("weapon_atlases", {})
	_check(dv_after.has(DEATH_VFX.tex_path("death_chorus_rupture", "color"))
		and dv_after.has(DEATH_VFX.tex_path("death_chorus_ichor", "color"))
		and dv_after.has(DEATH_VFX.tex_path("death_glasswright_shatter", "color")),
		"warmup_delta loads chorus and glasswright death_vfx for reinforcements")
	_check(ATLAS_STOCK.has_cached("res://fx/atlases/death/chorus/tissue_tear_color.png")
		and ATLAS_STOCK.has_cached("res://fx/atlases/death/chorus/ichor_jet_color.png"),
		"warmup_delta loads chorus rupture atlases for reinforcements")
	_check(lw_after.has("res://fx/atlases/weapons/lw_body_core_star/lw_body_core_star_color.png"),
		"warmup_delta loads reinforcement weapon atlases")
	_check(ATLAS_STOCK.has_cached(CAGE.map_path(3, "field")) and ATLAS_STOCK.has_cached(CAGE.map_path(3, "wave"))
		and not ATLAS_STOCK.has_cached(CAGE.map_path(1, "field")),
		"warmup_delta loads the shield maps of a reinforcing Glasswright ship only")
	_check(fx_sh.late_shader_count() == 0, "warmup_delta incurs zero late shader compiles")
	fx_sh.release(false)
	fx_sh.free()
	h_sh.free()

	# Chorus + Eclipse unshielded battle skips shield/combustion/metal-only combat VFX atlases.
	STATIC_CACHES.clear_all()
	var h_ce := Node3D.new()
	world.add_child(h_ce)
	var fx_ce = _new_fx(world, cam, 0)
	_add_box_ship(h_ce, fx_ce, "ch1", "chorus", Vector3(-20.0, 0.0, 0.0), [["bio", "bioplasma"]], false)
	_add_box_ship(h_ce, fx_ce, "ec1", "eclipse", Vector3(20.0, 0.0, 0.0), [["gauss", "gauss"]], false)
	await fx_ce.warmup(cam, 0)
	var cv_ce: Dictionary = fx_ce.dstate.get("combat_vfx_textures", {})
	_check(cv_ce.has(COMBAT_VFX.atlas_path("wpn_impact_energy_core", "color"))
		and not cv_ce.has(COMBAT_VFX.atlas_path("shield_impact_ripple", "color"))
		and not cv_ce.has(COMBAT_VFX.atlas_path("shield_break_shatter", "color"))
		and not cv_ce.has(COMBAT_VFX.atlas_path("heavy_hit_breach_plume", "color"))
		and not cv_ce.has(COMBAT_VFX.atlas_path("wpn_trail_exhaust_plume", "color"))
		and not cv_ce.has(COMBAT_VFX.atlas_path("wpn_impact_kinetic_core", "color"))
		and not cv_ce.has(COMBAT_VFX.atlas_path("wpn_muzzle_flash_heavy", "color")),
		"unshielded chorus+eclipse battle skips shield, smoke, combustion and kinetic combat VFX atlases")
	var shield_maps := 0
	for fi in CAGE.FACTIONS.size():
		for map: String in CAGE.MAPS:
			shield_maps += int(ATLAS_STOCK.has_cached(CAGE.map_path(fi, map)))
	_check(shield_maps == 0, "unshielded chorus+eclipse battle loads no shield maps (%d)" % shield_maps)
	_check(ATLAS_STOCK.has_cached("res://fx/atlases/death/chorus/tissue_tear_color.png")
		and ATLAS_STOCK.has_cached("res://fx/atlases/death/chorus/ichor_jet_color.png"),
		"chorus battle loads chorus rupture atlases")
	fx_ce.release(false)
	fx_ce.free()
	h_ce.free()

	# Empty-roster gallery fallback loads the Stage 2 sheet of every core kind, all 25 combat VFX textures, and all lw_* books.
	STATIC_CACHES.clear_all()
	var fx_gal = _new_fx(world, cam, 0)
	await fx_gal.warmup(cam, 0)
	var cv_gal: Dictionary = fx_gal.dstate.get("combat_vfx_textures", {})
	var lw_gal := _lw_cached_paths(fx_gal)
	var core_gal: Dictionary = fx_gal.dstate.get("core_atlases", {})
	_check(cv_gal.size() == 25, "empty-roster fallback warms all 25 combat VFX textures (got %d)" % cv_gal.size())
	_check(lw_gal.size() == LW_BOOK.warm_paths(fx_gal).size(),
		"empty-roster fallback warms all %d lw_* weapon atlases (got %d)" % [LW_BOOK.warm_paths(fx_gal).size(), lw_gal.size()])
	_check(core_gal.has(DEATH_VFX.tex_path("death_sunward_core", "color"))
		and core_gal.has(DEATH_VFX.tex_path("death_hullbreaker_core", "color"))
		and core_gal.has(DEATH_VFX.tex_path("death_eclipse_void", "color")),
		"empty-roster fallback warms the Stage 2 sheet of every core kind")
	_check(_retired_core_paths(core_gal).is_empty(), "empty-roster fallback binds no retired 1024 px core sheet")
	fx_gal.release(false)
	fx_gal.free()


func _test_sliced_async_warmup(world: Node3D, cam: Camera3D) -> void:
	STATIC_CACHES.clear_all()
	var h_async := Node3D.new()
	world.add_child(h_async)
	var fx_async = _new_fx(world, cam, 6)
	_add_box_ship(h_async, fx_async, "as1", "sunward", Vector3(-20.0, 0.0, 0.0), [["battery", "battery"], ["lance", "lance"]], true)
	_add_box_ship(h_async, fx_async, "as2", "eclipse", Vector3(20.0, 0.0, 0.0), [["gauss", "gauss"], ["torp", "torp"]], false)
	# Exercise frame-budgeted sliced collection directly (headless dummy renderer never fires frame_post_draw).
	var pre: Dictionary = fx_async._prefetch_battle_atlases()
	var ok_atlases: bool = await fx_async._collect_atlases_sliced(pre["paths"])
	var ok_books: bool = await fx_async._collect_book_sliced()
	_check(ok_atlases and ok_books and ATLAS_STOCK.pending_count() == 0 and LW_BOOK._pending.is_empty(),
		"sliced async atlas and book collection drains pending loads across process_frame budgets")
	# Confirm warmup finishes cleanly with zero late shaders once stock is resident.
	fx_async.warmup_batch = 0
	await fx_async.warmup(cam, 0)
	_check(fx_async.warmed and ATLAS_STOCK.pending_count() == 0 and fx_async.late_shader_count() == 0,
		"warmup after sliced prefetch completes cleanly with zero late shaders (warmed=%s pending=%d late=%d)" % [
			str(fx_async.warmed), ATLAS_STOCK.pending_count(), fx_async.late_shader_count()])
	fx_async.release(false)
	fx_async.free()
	h_async.free()
	# Also verify collect_queue_slice yields mid-queue when the budget is tight, from 1 usec. Issue 4420: a slice first
	# spends the budget on settling threaded loads, and returns with nothing loaded if that alone used it up. On a slow
	# hosted CPU that took 1 usec every time, so ten tries all came back empty. A slice that loads nothing now doubles the
	# budget, which stays far below one load (over 1000 usec), so only the split between loads ends a slice.
	STATIC_CACHES.clear_all()
	var tight_q: Array = [
		["res://fx/atlases/death/small/flash_color.png", "common"],
		["res://fx/atlases/death/small/vent_color.png", "common"],
		["res://fx/atlases/death/small/cool_color.png", "common"],
	]
	var slices := 0   # only the ones that loaded something
	var budget_usec := 1
	while not tight_q.is_empty() and budget_usec < 1000000:
		var before := tight_q.size()
		ATLAS_STOCK.collect_queue_slice(tight_q, budget_usec, false)
		if tight_q.size() < before:
			slices += 1
		else:
			budget_usec *= 2
	_check(tight_q.is_empty() and slices >= 2 and ATLAS_STOCK.cached_count() == 3,
		"collect_queue_slice splits loads across slices under a tight budget (slices=%d, budget %d usec)" % [slices, budget_usec])
	_check(FX.WARMUP_THREADED_TIMEOUT_MS >= 10000,
		"sliced threaded warmup uses a generous overall safety timeout (%d ms)" % FX.WARMUP_THREADED_TIMEOUT_MS)


func _test_lru_eviction_and_budget() -> void:
	STATIC_CACHES.clear_all()
	ATLAS_STOCK.max_faction_buckets = 3
	ATLAS_STOCK.set_active_factions([])

	var common_p := "res://fx/atlases/death/small/flash_color.png"
	var shared_p := "res://fx/atlases/death/small/vent_color.png"
	var p_sun := DEATH_VFX.tex_path("death_sunward_core", "color")
	var p_hul := DEATH_VFX.tex_path("death_hullbreaker_core", "color")
	var p_mer := DEATH_VFX.tex_path("death_meridian_arc_blast", "color")
	var p_gla := DEATH_VFX.tex_path("death_glasswright_shatter", "color")
	var p_ecl := DEATH_VFX.tex_path("death_eclipse_void", "color")
	var p_cho := DEATH_VFX.tex_path("death_chorus_rupture", "color")

	ATLAS_STOCK.fetch(common_p, ATLAS_STOCK.COMMON_BUCKET)
	ATLAS_STOCK.fetch(p_sun, "sunward")
	ATLAS_STOCK.fetch(shared_p, "sunward")
	ATLAS_STOCK.fetch(p_hul, "hullbreakers")
	ATLAS_STOCK.fetch(p_mer, "meridian")
	ATLAS_STOCK.fetch(shared_p, "meridian")
	_check(ATLAS_STOCK.resident_factions() == ["sunward", "hullbreakers", "meridian"],
		"first three factions reside in LRU order")

	# 4th faction evicts oldest (sunward), keeps shared_p (still in meridian) and common_p.
	ATLAS_STOCK.fetch(p_gla, "glasswrights")
	_check(ATLAS_STOCK.resident_factions() == ["hullbreakers", "meridian", "glasswrights"],
		"4th faction evicts oldest faction bucket (sunward)")
	_check(not ATLAS_STOCK.has_cached(p_sun) and ATLAS_STOCK.has_cached(shared_p) and ATLAS_STOCK.has_cached(common_p),
		"evicting sunward drops exclusive texture while keeping shared and common textures")

	# 5th faction evicts hullbreakers.
	ATLAS_STOCK.fetch(p_ecl, "eclipse")
	_check(ATLAS_STOCK.resident_factions() == ["meridian", "glasswrights", "eclipse"],
		"5th faction evicts next oldest bucket (hullbreakers)")
	_check(not ATLAS_STOCK.has_cached(p_hul) and ATLAS_STOCK.has_cached(common_p),
		"hullbreakers exclusive texture evicted while common remains resident")

	# Touch meridian so glasswrights becomes oldest, then load chorus.
	ATLAS_STOCK.touch_factions(["meridian"])
	ATLAS_STOCK.fetch(p_cho, "chorus")
	_check(ATLAS_STOCK.resident_factions() == ["eclipse", "meridian", "chorus"],
		"touch_factions refreshes LRU rank before next eviction")
	_check(not ATLAS_STOCK.has_cached(p_gla) and ATLAS_STOCK.has_cached(p_mer),
		"oldest untouched faction (glasswrights) evicted while touched meridian stays")

	# VRAM byte-budget eviction cap.
	STATIC_CACHES.clear_all()
	ATLAS_STOCK.max_faction_buckets = 6
	ATLAS_STOCK.max_faction_vram_bytes = 1
	ATLAS_STOCK.set_active_factions([])
	ATLAS_STOCK.fetch(common_p, ATLAS_STOCK.COMMON_BUCKET)
	ATLAS_STOCK.fetch(p_sun, "sunward")
	ATLAS_STOCK.fetch(p_hul, "hullbreakers")
	_check(ATLAS_STOCK.resident_factions() == ["hullbreakers"]
		and not ATLAS_STOCK.has_cached(p_sun) and ATLAS_STOCK.has_cached(common_p),
		"faction VRAM byte cap evicts older faction buckets while preserving common bucket")

	# Issue 4106 R2 (Blocker 4): stale LRU entries (not in _buckets) must be purged without infinite-looping.
	STATIC_CACHES.clear_all()
	ATLAS_STOCK.max_faction_buckets = 3
	ATLAS_STOCK.set_active_factions([])
	ATLAS_STOCK.fetch(p_sun, "sunward")
	ATLAS_STOCK.fetch(p_hul, "hullbreakers")
	ATLAS_STOCK.fetch(p_mer, "meridian")
	ATLAS_STOCK._faction_lru.insert(0, "stale_ghost_faction")
	ATLAS_STOCK._faction_lru.insert(1, "stale_ghost_faction")
	ATLAS_STOCK._faction_lru.insert(2, ATLAS_STOCK.COMMON_BUCKET)
	ATLAS_STOCK.set_active_factions([])
	_check(ATLAS_STOCK.resident_factions() == ["sunward", "hullbreakers", "meridian"]
		and ATLAS_STOCK.has_cached(p_sun) and ATLAS_STOCK.has_cached(p_hul) and ATLAS_STOCK.has_cached(p_mer),
		"stale LRU entries are purged cleanly during eviction without infinite-looping or dropping real buckets")
	ATLAS_STOCK._faction_lru.append("stale_direct_bucket")
	_check(ATLAS_STOCK._evict_bucket("stale_direct_bucket") == 0
		and not ("stale_direct_bucket" in ATLAS_STOCK.resident_factions()),
		"_evict_bucket removes stale LRU entry even when bucket is absent from _buckets")


func _test_dictionary_ship_entries(world: Node3D, cam: Camera3D) -> void:
	# Issue 4106 R2 (Blocker 5): Dictionary ship entries in fx.ships must never dot-access s.faction.
	var fx_dict = _new_fx(world, cam, 0)
	fx_dict.ships["dict_chorus"] = {
		"faction": "chorus",
		"shielded": false,
		"warm_weapons": [["chorus", "bio", "bioplasma"]],
	}
	fx_dict.ships["dict_sunward"] = {
		"faction": "voidsworn",
		"shielded": true,
	}
	fx_dict.ships["dict_empty"] = {"no_faction": true}
	var scope: Dictionary = fx_dict._roster_scope()
	var core_facs: Array = CORE_MOD._effective_factions(fx_dict)
	var has_chorus_before: bool = DEBRIS_MOD._needs_chorus(fx_dict)
	var lw_paths: Array = LW_BOOK.warm_paths(fx_dict)
	_check(scope.get("factions", []) == ["chorus", "sunward"]
		and bool(scope.get("has_shield", false))
		and bool(scope.get("has_loadout_meta", false))
		and bool(scope.get("scoped", false)),
		"_roster_scope safely extracts faction, shielded and warm_weapons from Dictionary ship entries")
	_check(core_facs == ["chorus", "sunward"],
		"core._effective_factions safely extracts canonical factions from Dictionary ship entries")
	_check(has_chorus_before and not lw_paths.is_empty(),
		"debris._needs_chorus and book.warm_paths safely inspect Dictionary ship entries")
	fx_dict.ships.erase("dict_chorus")
	_check(not DEBRIS_MOD._needs_chorus(fx_dict),
		"debris._needs_chorus returns false for Dictionary entries without chorus")
	fx_dict.ships.clear()
	fx_dict.release(false)
	fx_dict.free()


func _test_encounter_state_reset_and_shutdown(world: Node3D, cam: Camera3D) -> void:
	STATIC_CACHES.clear_all()
	var fx_node = _new_fx(world, cam, 0)
	var p := "res://fx/atlases/death/small/flash_color.png"
	ATLAS_STOCK.fetch(p, "sunward")
	fx_node.dstate["death_links"] = [{"stale": true}]
	fx_node.dstate["shield_surface_followers"] = [{"stale": true}]
	fx_node.dstate["lw_attached"] = [{"stale": true}]
	fx_node.dstate["pen_stop_at"] = {1: 4.5}
	fx_node.dstate["shield_refract"] = {"stale": 99.0}
	fx_node.reset_encounter()
	_check(not fx_node.dstate.has("death_links")
		and not fx_node.dstate.has("shield_surface_followers")
		and not fx_node.dstate.has("lw_attached")
		and not fx_node.dstate.has("pen_stop_at")
		and not fx_node.dstate.has("shield_refract"),
		"reset_encounter clears encounter-only arrays and dicts (death_links, followers, lw_attached, pen_stop_at, shield_refract)")
	_check(ATLAS_STOCK.has_cached(p), "reset_encounter preserves persistent FX atlas stock")
	fx_node.release(false)
	fx_node.free()

	# Shutdown cleanup via StaticCaches.clear_all().
	_check(ATLAS_STOCK.cached_count() > 0, "stock non-empty before StaticCaches.clear_all")
	STATIC_CACHES.clear_all()
	_check(ATLAS_STOCK.cached_count() == 0 and ATLAS_STOCK.pending_count() == 0
		and ATLAS_STOCK.resident_factions().is_empty() and ATLAS_STOCK.total_vram_bytes() == 0
		and ATLAS_STOCK.max_faction_buckets == ATLAS_STOCK.MAX_FACTION_BUCKETS
		and ATLAS_STOCK.max_faction_vram_bytes == ATLAS_STOCK.MAX_FACTION_VRAM_BYTES,
		"StaticCaches.clear_all releases all cached textures, pending requests, LRU state and caps")


func _write_ctex_hdr(path: String, w: int, h: int, flags: int, data_fmt: int, mips: int, img_fmt: int) -> void:
	var buf := PackedByteArray()
	buf.resize(52)
	buf.encode_u32(0, 0x32545347)
	buf.encode_u32(4, 1)
	buf.encode_u32(8, w)
	buf.encode_u32(12, h)
	buf.encode_u32(16, flags)
	buf.encode_u32(36, data_fmt)
	buf.encode_u16(40, w)
	buf.encode_u16(42, h)
	buf.encode_u32(44, mips)
	buf.encode_u32(48, img_fmt)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_buffer(buf)
		f.close()


func _test_vram_format_accounting_and_defaults() -> void:
	STATIC_CACHES.clear_all()
	_check(ATLAS_STOCK.MAX_FACTION_BUCKETS == 3 and ATLAS_STOCK.MAX_FACTION_VRAM_BYTES == 384 * 1024 * 1024
		and ATLAS_STOCK.max_faction_buckets == 3 and ATLAS_STOCK.max_faction_vram_bytes == 384 * 1024 * 1024,
		"default faction caps are 3 buckets and 384 MiB")
	var fixtures := [
		["rgba8_nomip", Image.FORMAT_RGBA8, false, 16 * 1024 * 1024],
		["rgba8_mip", Image.FORMAT_RGBA8, true, int((16 * 1024 * 1024 * 4) / 3.0)],
		["bptc_nomip", Image.FORMAT_BPTC_RGBA, false, 4 * 1024 * 1024],
		["bptc_mip", Image.FORMAT_BPTC_RGBA, true, int((4 * 1024 * 1024 * 4) / 3.0)],
	]
	for row: Array in fixtures:
		var fmt: Image.Format = row[1]
		var img := Image.create_empty(2048, 2048, row[2] is bool and row[2], fmt)
		var tex := ImageTexture.create_from_image(img)
		var got := ATLAS_STOCK._estimate_bytes(tex)
		var want := int(row[3])
		_check(absf(float(got - want)) <= float(want) * 0.001,
			"_estimate_bytes(%s 2048x2048) matches format bytes (got=%d want=%d)" % [str(row[0]), got, want])
	var ctex_path := "user://ctex_hdr_5093.ctex"
	_write_ctex_hdr(ctex_path, 2048, 2048, 0x0C800000, 0, 11, Image.FORMAT_BPTC_RGBA)
	var bptc_hdr := ATLAS_STOCK._ctex_header_bytes(ctex_path, 1, 1)
	_write_ctex_hdr(ctex_path, 2048, 2048, 0x0C000000, 2, 0, Image.FORMAT_RGBA8)
	var rgba_hdr := ATLAS_STOCK._ctex_header_bytes(ctex_path, 1, 1)
	_write_ctex_hdr(ctex_path, 2048, 2048, 1 << 23, 3, 0, Image.FORMAT_RGBA8)
	var basis_hdr := ATLAS_STOCK._ctex_header_bytes(ctex_path, 1, 1)
	DirAccess.remove_absolute(ctex_path)
	_check(bptc_hdr == int((4 * 1024 * 1024 * 4) / 3.0) and rgba_hdr == 16 * 1024 * 1024
		and basis_hdr == int((4 * 1024 * 1024 * 4) / 3.0) and ATLAS_STOCK._ctex_header_bytes(ctex_path, 1, 1) == -1,
		"GST2 .ctex header parser decodes BPTC, unmipped RGBA8, Basis Universal and missing path cleanly")
	STATIC_CACHES.clear_all()
	ATLAS_STOCK.set_active_factions([])
	var common_p := "res://fx/atlases/death/small/flash_color.png"
	var p_sun := DEATH_VFX.tex_path("death_sunward_core", "color")
	var p_hul := DEATH_VFX.tex_path("death_hullbreaker_core", "color")
	var p_mer := DEATH_VFX.tex_path("death_meridian_arc_blast", "color")
	var p_gla := DEATH_VFX.tex_path("death_glasswright_shatter", "color")
	ATLAS_STOCK.fetch(common_p, ATLAS_STOCK.COMMON_BUCKET)
	ATLAS_STOCK.fetch(p_sun, "sunward")
	ATLAS_STOCK.fetch(p_hul, "hullbreakers")
	ATLAS_STOCK.fetch(p_mer, "meridian")
	ATLAS_STOCK.fetch(p_gla, "glasswrights")
	_check(ATLAS_STOCK.resident_factions() == ["hullbreakers", "meridian", "glasswrights"]
		and not ATLAS_STOCK.has_cached(p_sun) and ATLAS_STOCK.has_cached(common_p),
		"default 3-faction cap auto-evicts oldest faction on 4th fetch while keeping common resident")
	_check(ATLAS_STOCK.common_vram_bytes() > 0 and ATLAS_STOCK.faction_vram_bytes() > 0
		and ATLAS_STOCK.common_vram_bytes() + ATLAS_STOCK.faction_vram_bytes() == ATLAS_STOCK.total_vram_bytes(),
		"common_vram_bytes + faction_vram_bytes equals total_vram_bytes")
	_check(ATLAS_STOCK.bucket_vram_bytes("sunward") == 0 and ATLAS_STOCK.bucket_vram_bytes("glasswrights") > 0
		and ATLAS_STOCK.bucket_vram_bytes("corsair") == ATLAS_STOCK.bucket_vram_bytes("hullbreakers"),
		"bucket_vram_bytes reports canonical per-bucket bytes accurately")


func _weak_stock_refs(paths: Array[String]) -> Array[WeakRef]:
	var out: Array[WeakRef] = []
	for p in paths:
		var t: Variant = ATLAS_STOCK._entries.get(ATLAS_STOCK.normalize_path(p))
		out.append(weakref(t) if t is Object else null)
	return out


func _test_stage_reuse_eviction_releases_textures(world: Node3D, cam: Camera3D) -> void:
	STATIC_CACHES.clear_all()
	var fx = _new_fx(world, cam, 0)
	ATLAS_STOCK.register_fx(fx)
	var chorus_paths: Array[String] = []
	for asset: String in ["death_chorus_rupture", "death_chorus_ichor"]:
		for ch: String in ["color", "flow", "thickness", "normal"]:
			chorus_paths.append(DEATH_VFX.tex_path(asset, ch))
	# Battle 1: Chorus on kept stage; emit both pooled death_vfx cards, then park/reset encounter.
	var h1 := Node3D.new()
	world.add_child(h1)
	_add_box_ship(h1, fx, "ch_r1", "chorus", Vector3(-20.0, 0.0, 0.0), [["bio", "bioplasma"]], false)
	await fx.warmup(cam, 0)
	DEATH_VFX.emit_chorus_rupture(fx, null, Vector3.ZERO, Vector3.UP, fx.now, 10.0)
	DEATH_VFX.emit_chorus_ichor(fx, null, Vector3.ZERO, Vector3.RIGHT, fx.now, 10.0)
	fx.reset_encounter()
	h1.free()
	await process_frame
	var weaks: Array[WeakRef] = _weak_stock_refs(chorus_paths)
	var dv_b1: Dictionary = fx.dstate.get("death_vfx_atlases", {})
	var all_alive := true
	for i in chorus_paths.size():
		if not ATLAS_STOCK.has_cached(chorus_paths[i]) or not dv_b1.has(chorus_paths[i]) \
				or weaks[i] == null or weaks[i].get_ref() == null:
			all_alive = false
	_check(all_alive, "stage reuse battle 1 caches all 8 Chorus death_vfx sheets in stock and fx.dstate")
	# Battles 2-4: Meridian, Eclipse, Glasswrights on the same kept stage evict Chorus.
	for row: Array in [
		["me_r2", "meridian", [["lance", "lance"]]],
		["ec_r3", "eclipse", [["gauss", "gauss"]]],
		["gl_r4", "glasswrights", [["torp", "startorp"]]],
	]:
		var hk := Node3D.new()
		world.add_child(hk)
		_add_box_ship(hk, fx, str(row[0]), str(row[1]), Vector3(20.0, 0.0, 0.0), row[2] as Array, false)
		var plan: Dictionary = fx.stage_warm_plan()
		await fx.warmup_delta(cam, plan, 0)
		fx.stage_warm.note(plan)
		fx.reset_encounter()
		hk.free()
		await process_frame
	var dv_ev: Dictionary = fx.dstate.get("death_vfx_atlases", {})
	var core_ev: Dictionary = fx.dstate.get("core_atlases", {})
	var still_stock := 0
	var still_dstate := 0
	var still_weak := 0
	for i in chorus_paths.size():
		if ATLAS_STOCK.has_cached(chorus_paths[i]):
			still_stock += 1
		if dv_ev.has(chorus_paths[i]) or core_ev.has(chorus_paths[i]):
			still_dstate += 1
		if weaks[i] != null and weaks[i].get_ref() != null:
			still_weak += 1
	_check(ATLAS_STOCK.bucket_vram_bytes("chorus") == 0 and still_stock == 0
		and still_dstate == 0 and still_weak == 0,
		"stage reuse eviction drops all 8 Chorus sheets from stock, dstate, pools and releases WeakRefs (stock=%d dstate=%d weak=%d)" % [
			still_stock, still_dstate, still_weak])
	# Battle 5: returning to Chorus on the same kept stage re-warms cleanly under cover.
	var h5 := Node3D.new()
	world.add_child(h5)
	_add_box_ship(h5, fx, "ch_r5", "chorus", Vector3(-20.0, 0.0, 0.0), [["bio", "bioplasma"]], false)
	var plan5: Dictionary = fx.stage_warm_plan()
	var chorus_in_plan5: bool = "chorus" in (plan5.get("factions", []) as Array)
	await fx.warmup_delta(cam, plan5, 0)
	var dv_b5: Dictionary = fx.dstate.get("death_vfx_atlases", {})
	var reloaded: bool = chorus_in_plan5 and int(fx.late_shader_count()) == 0
	for p in chorus_paths:
		if not ATLAS_STOCK.has_cached(p) or not dv_b5.has(p):
			reloaded = false
	_check(reloaded, "returning to Chorus on kept stage re-detects missing bucket and reloads cleanly")
	fx.reset_encounter()
	h5.free()
	await process_frame
	var dv_b5_post: Dictionary = fx.dstate.get("death_vfx_atlases", {})
	var survived_reset := true
	for p in chorus_paths:
		if not ATLAS_STOCK.has_cached(p) or not dv_b5_post.has(p):
			survived_reset = false
	_check(survived_reset, "reloaded Chorus sheets survive subsequent reset_encounter()")
	fx.release(false)
	fx.free()
	STATIC_CACHES.clear_all()


func _collect_evicted_from_mat(mat: Variant, label: String, evicted_set: Dictionary, hits: Array[String]) -> void:
	var sm := mat as ShaderMaterial
	if sm == null or sm.shader == null:
		return
	for u in sm.shader.get_shader_uniform_list():
		if (u as Dictionary).get("type") is int and int((u as Dictionary).get("type")) == TYPE_OBJECT:
			var uname := str((u as Dictionary).get("name", ""))
			var v: Variant = sm.get_shader_parameter(uname)
			if v is Texture2D:
				var np := ATLAS_STOCK.normalize_path((v as Resource).resource_path)
				if evicted_set.has(np):
					hits.append("%s.%s=%s" % [label, uname, np])


func _collect_evicted_from_val(val: Variant, label: String, evicted_set: Dictionary, hits: Array[String], seen: Dictionary) -> void:
	if val == null:
		return
	if val is Texture2D:
		var np := ATLAS_STOCK.normalize_path((val as Resource).resource_path)
		if evicted_set.has(np):
			hits.append("%s=%s" % [label, np])
		return
	if val is ShaderMaterial:
		var oid := (val as Object).get_instance_id()
		if seen.has(oid):
			return
		seen[oid] = true
		_collect_evicted_from_mat(val, label, evicted_set, hits)
		return
	if val is Node:
		var n := val as Node
		var nid := n.get_instance_id()
		if seen.has(nid) or n.is_queued_for_deletion():
			return
		seen[nid] = true
		if n is GeometryInstance3D:
			var gi := n as GeometryInstance3D
			_collect_evicted_from_mat(gi.material_override, label + ".override", evicted_set, hits)
			if gi is MeshInstance3D:
				var mi := gi as MeshInstance3D
				for si in mi.get_surface_override_material_count():
					_collect_evicted_from_mat(mi.get_surface_override_material(si), "%s.surf_over[%d]" % [label, si], evicted_set, hits)
				for si in (mi.mesh.get_surface_count() if mi.mesh != null else 0):
					_collect_evicted_from_mat(mi.mesh.surface_get_material(si), "%s.surf[%d]" % [label, si], evicted_set, hits)
		for mk in n.get_meta_list():
			_collect_evicted_from_val(n.get_meta(mk, null), "%s.meta(%s)" % [label, str(mk)], evicted_set, hits, seen)
		for child in n.get_children():
			_collect_evicted_from_val(child, "%s/%s" % [label, str(child.name)], evicted_set, hits, seen)
		return
	if val is Dictionary:
		var d := val as Dictionary
		for k in d:
			var ks := ATLAS_STOCK.normalize_path(str(k))
			if evicted_set.has(ks):
				hits.append("%s[%s]" % [label, ks])
			_collect_evicted_from_val(d[k], "%s[%s]" % [label, str(k)], evicted_set, hits, seen)
		return
	if val is Array:
		var a := val as Array
		for i in a.size():
			_collect_evicted_from_val(a[i], "%s[%d]" % [label, i], evicted_set, hits, seen)
		return
	if val is Object and is_instance_valid(val):
		var obj := val as Object
		var oid := obj.get_instance_id()
		if seen.has(oid):
			return
		seen[oid] = true
		if obj.get("free_by_key") is Dictionary:
			_collect_evicted_from_val(obj.get("free_by_key"), label + ".free_by_key", evicted_set, hits, seen)
		if obj.get("node") is Node:
			_collect_evicted_from_val(obj.get("node"), label + ".node", evicted_set, hits, seen)


func _find_evicted_refs_in_fx(fx: Node, evicted_paths: Dictionary) -> Array[String]:
	var hits: Array[String] = []
	var seen := {}
	_collect_evicted_from_val(fx, "fx", evicted_paths, hits, seen)
	_collect_evicted_from_val(fx.get("dstate"), "fx.dstate", evicted_paths, hits, seen)
	_collect_evicted_from_val(fx.get("_pilot_stock"), "fx._pilot_stock", evicted_paths, hits, seen)
	_collect_evicted_from_val(fx.get("flip_batches"), "fx.flip_batches", evicted_paths, hits, seen)
	_collect_evicted_from_val(fx.get("_shield_textures"), "fx._shield_textures", evicted_paths, hits, seen)
	return hits


func _has_star_pool_entry(fx: Node) -> bool:
	var pp: Variant = (fx.get("dstate") as Dictionary).get("projectile_pool")
	if not (pp is Dictionary):
		return false
	for k in (pp as Dictionary):
		if str(k).begins_with("star|glasswrights") and (pp as Dictionary)[k] is Array and not ((pp as Dictionary)[k] as Array).is_empty():
			return true
	return false


func _test_glasswright_star_eviction_and_stage_invariant(world: Node3D, cam: Camera3D) -> void:
	STATIC_CACHES.clear_all()
	var fx = _new_fx(world, cam, 0)
	ATLAS_STOCK.register_fx(fx)
	var star_paths: Array[String] = []
	var star_set := {}
	for kind: String in ["lw_body_core_star", "lw_body_glints_star", "lw_trail_wake_star"]:
		for ch: String in ["color", "flow", "thickness"]:
			var p := ATLAS_STOCK.normalize_path(LW_BOOK.DIR + "%s/%s_%s.png" % [kind, kind, ch])
			star_paths.append(p)
			star_set[p] = true
	# Battle 1: Sunward vs Glasswrights builds pooled Glasswrights star projectile (9 _star/ sheets).
	var h1 := Node3D.new()
	world.add_child(h1)
	_add_box_ship(h1, fx, "gs_sun1", "sunward", Vector3(-20.0, 0.0, 0.0), [["battery", "battery"]], true)
	_add_box_ship(h1, fx, "gs_gla1", "glasswrights", Vector3(20.0, 0.0, 0.0), [["torp", "startorp"]], true)
	await fx.warmup(cam, 0)
	fx.reset_encounter()
	h1.free()
	await process_frame
	var weaks: Array[WeakRef] = _weak_stock_refs(star_paths)
	var all_star_cached := _has_star_pool_entry(fx) and star_paths.size() == 9
	for i in star_paths.size():
		if not ATLAS_STOCK.has_cached(star_paths[i]) or weaks[i] == null or weaks[i].get_ref() == null:
			all_star_cached = false
	_check(all_star_cached, "Sunward vs Glasswrights caches all 9 _star/ sheets and pooled star projectile")
	# Battles 2-3: Sunward vs Meridian, then Sunward vs Eclipse evicts Glasswrights under 3-bucket cap.
	for row: Array in [
		["gs_sun2", "gs_mer2", "meridian", [["lance", "lance"]]],
		["gs_sun3", "gs_ecl3", "eclipse", [["gauss", "gauss"]]],
	]:
		var hk := Node3D.new()
		world.add_child(hk)
		_add_box_ship(hk, fx, str(row[0]), "sunward", Vector3(-20.0, 0.0, 0.0), [["battery", "battery"]], true)
		_add_box_ship(hk, fx, str(row[1]), str(row[2]), Vector3(20.0, 0.0, 0.0), row[3] as Array, false)
		var plan: Dictionary = fx.stage_warm_plan()
		await fx.warmup_delta(cam, plan, 0)
		fx.stage_warm.note(plan)
		fx.reset_encounter()
		hk.free()
		await process_frame
	var still_stock := 0
	var still_weak := 0
	for i in star_paths.size():
		if ATLAS_STOCK.has_cached(star_paths[i]):
			still_stock += 1
		if weaks[i] != null and weaks[i].get_ref() != null:
			still_weak += 1
	var leaked_refs := _find_evicted_refs_in_fx(fx, star_set)
	_check(ATLAS_STOCK.bucket_vram_bytes("glasswrights") == 0 and still_stock == 0
		and still_weak == 0 and not _has_star_pool_entry(fx) and leaked_refs.is_empty(),
		"Glasswrights eviction drops pooled star body, releases all 9 _star/ WeakRefs, and leaves zero stage refs (stock=%d weak=%d refs=%s)" % [
			still_stock, still_weak, str(leaked_refs.slice(0, 4))])
	# Battle 4: Glasswrights returns -> star projectile + 9 _star/ sheets rebuild and survive subsequent reset_encounter().
	var h4 := Node3D.new()
	world.add_child(h4)
	_add_box_ship(h4, fx, "gs_sun4", "sunward", Vector3(-20.0, 0.0, 0.0), [["battery", "battery"]], true)
	_add_box_ship(h4, fx, "gs_gla4", "glasswrights", Vector3(20.0, 0.0, 0.0), [["torp", "startorp"]], true)
	var plan4: Dictionary = fx.stage_warm_plan()
	var gla_in_plan4: bool = "glasswrights" in (plan4.get("factions", []) as Array)
	await fx.warmup_delta(cam, plan4, 0)
	fx.stage_warm.note(plan4)
	fx.reset_encounter()
	h4.free()
	await process_frame
	var rebuilt_survived := gla_in_plan4 and int(fx.late_shader_count()) == 0 and _has_star_pool_entry(fx)
	for p in star_paths:
		if not ATLAS_STOCK.has_cached(p):
			rebuilt_survived = false
	_check(rebuilt_survived, "returning to Glasswrights rebuilds pooled star projectile + 9 _star/ sheets and survives subsequent reset_encounter()")
	fx.release(false)
	fx.free()
	STATIC_CACHES.clear_all()


func _test_eviction_seeded_differential() -> void:
	STATIC_CACHES.clear_all()
	var facs: Array[String] = ["sunward", "hullbreakers", "meridian", "glasswrights", "eclipse", "chorus"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 5093
	var cap := 3
	var byte_cap := 96
	ATLAS_STOCK.max_faction_buckets = cap
	ATLAS_STOCK.max_faction_vram_bytes = byte_cap
	# Synthetic 16-byte/32-byte/64-byte RGBA8 textures (2x2=16, 4x2=32, 4x4=64 bytes).
	var tex_pool: Dictionary = {}
	var sizes: Array[Vector2i] = [Vector2i(2, 2), Vector2i(4, 2), Vector2i(4, 4)]
	for f in facs:
		for k in 2:
			var sz: Vector2i = sizes[(facs.find(f) + k) % sizes.size()]
			var p := "res://synthetic_5093/%s_%d.png" % [f, k]
			tex_pool[p] = ImageTexture.create_from_image(Image.create_empty(sz.x, sz.y, false, Image.FORMAT_RGBA8))
	var common_p := "res://synthetic_5093/common.png"
	var common_tex := ImageTexture.create_from_image(Image.create_empty(2, 2, false, Image.FORMAT_RGBA8))
	ATLAS_STOCK._store_tex(common_p, common_tex, {"common": true})
	# Plain reference model tracking buckets, lru, bytes and active set.
	var ref_buckets := {"common": {common_p: true}}
	var ref_entry_bytes := {common_p: 16}
	var ref_lru: Array = []
	var ref_active := {}
	var ref_evict := func(prot: Dictionary) -> void:
		while true:
			var fbytes := 0
			for p in ref_entry_bytes:
				if not (ref_buckets["common"] as Dictionary).has(p):
					fbytes += int(ref_entry_bytes[p])
			var over_c := ref_lru.size() > cap
			var over_b := fbytes > byte_cap and ref_lru.size() > 1
			if not over_c and not over_b:
				break
			var victim := ""
			for cand in ref_lru:
				if not prot.has(cand):
					victim = cand
					break
			if victim.is_empty():
				break
			ref_lru.erase(victim)
			var vp: Dictionary = ref_buckets.get(victim, {})
			ref_buckets.erase(victim)
			for p in vp.keys():
				var still := false
				for b in ref_buckets:
					if (ref_buckets[b] as Dictionary).has(p):
						still = true
						break
				if not still:
					ref_entry_bytes.erase(p)
	var mismatches := 0
	for step in 120:
		var op := rng.randi() % 3
		if op == 0:
			var f := facs[rng.randi() % facs.size()]
			var p := "res://synthetic_5093/%s_%d.png" % [f, rng.randi() % 2]
			var tex: ImageTexture = tex_pool[p]
			ATLAS_STOCK._store_tex(p, tex, {f: true})
			var bset: Dictionary = ref_buckets.get(f, {})
			bset[p] = true
			ref_buckets[f] = bset
			ref_entry_bytes[p] = tex.get_width() * tex.get_height() * 4
			ref_lru.erase(f)
			ref_lru.append(f)
			var prot := ref_active.duplicate()
			prot[f] = true
			ref_evict.call(prot)
		elif op == 1:
			var chosen: Array[String] = []
			for _j in (rng.randi() % 3):
				chosen.append(facs[rng.randi() % facs.size()])
			ATLAS_STOCK.set_active_factions(chosen)
			ref_active.clear()
			for f in chosen:
				ref_active[f] = true
				if ref_buckets.has(f):
					ref_lru.erase(f)
					ref_lru.append(f)
			ref_evict.call(ref_active)
		else:
			var f := facs[rng.randi() % facs.size()]
			ATLAS_STOCK.touch_factions([f])
			var prot := ref_active.duplicate()
			prot[f] = true
			if ref_buckets.has(f):
				ref_lru.erase(f)
				ref_lru.append(f)
			ref_evict.call(prot)
		var ref_fbytes := 0
		for p in ref_entry_bytes:
			if not (ref_buckets["common"] as Dictionary).has(p):
				ref_fbytes += int(ref_entry_bytes[p])
		if ATLAS_STOCK.resident_factions() != ref_lru \
				or ATLAS_STOCK.faction_vram_bytes() != ref_fbytes \
				or ATLAS_STOCK.common_vram_bytes() != 16 \
				or ATLAS_STOCK.common_vram_bytes() + ATLAS_STOCK.faction_vram_bytes() != ATLAS_STOCK.total_vram_bytes():
			mismatches += 1
	_check(mismatches == 0, "seeded 120-step differential check matches reference LRU and byte-cap model (mismatches=%d)" % mismatches)
	STATIC_CACHES.clear_all()


func _test_park_while_live_releases_on_reset(world: Node3D, cam: Camera3D) -> void:
	STATIC_CACHES.clear_all()
	var fake_stage := StrStageNode.new()
	root.add_child(fake_stage)
	var fx = _new_fx(world, cam, 0)
	ATLAS_STOCK.register_fx(fx)
	var chorus_paths: Array[String] = []
	for asset: String in ["death_chorus_rupture", "death_chorus_ichor"]:
		for ch: String in ["color", "flow", "thickness", "normal"]:
			chorus_paths.append(DEATH_VFX.tex_path(asset, ch))
	var h := Node3D.new()
	world.add_child(h)
	_add_box_ship(h, fx, "pk_cho", "chorus", Vector3(-30.0, 0.0, 0.0), [["bio", "bioplasma"]], false)
	_add_box_ship(h, fx, "pk_sun", "sunward", Vector3(-10.0, 0.0, 0.0), [["battery", "battery"]], true)
	_add_box_ship(h, fx, "pk_mer", "meridian", Vector3(10.0, 0.0, 0.0), [["lance", "lance"]], false)
	_add_box_ship(h, fx, "pk_ecl", "eclipse", Vector3(30.0, 0.0, 0.0), [["gauss", "gauss"]], false)
	await fx.warmup(cam, 0)
	await process_frame
	ATLAS_STOCK.touch_factions(["sunward", "meridian", "eclipse"])
	var res4: Array = ATLAS_STOCK.resident_factions()
	var weaks: Array[WeakRef] = _weak_stock_refs(chorus_paths)
	_check(res4.size() == 4 and str(res4[0]) == "chorus" and weaks.size() == 8 and weaks[0] != null and weaks[0].get_ref() != null,
		"4 protected factions stay resident with chorus oldest in LRU (%s)" % str(res4))
	# Emit live Chorus cards and park BEFORE reset_encounter(), triggering eviction while cards are live.
	var live_r := DEATH_VFX.emit_chorus_rupture(fx, null, Vector3.ZERO, Vector3.UP, fx.now, 10.0)
	var live_i := DEATH_VFX.emit_chorus_ichor(fx, null, Vector3.ZERO, Vector3.RIGHT, fx.now, 10.0)
	var lr_v: Variant = live_r.get_meta("pic_live", false) if is_instance_valid(live_r) else false
	var li_v: Variant = live_i.get_meta("pic_live", false) if is_instance_valid(live_i) else false
	var cards_live: bool = (lr_v is bool and lr_v) and (li_v is bool and li_v)
	live_r = null
	live_i = null
	fx.park_encounter()
	var evicted_on_park: bool = ATLAS_STOCK.bucket_vram_bytes("chorus") == 0 and not ATLAS_STOCK.has_cached(chorus_paths[0])
	for n in fx.encounter_nodes():
		if is_instance_valid(n):
			(n as Node).free()
	fx.reset_encounter()
	h.free()
	await process_frame
	var dv_post: Dictionary = fx.dstate.get("death_vfx_atlases", {})
	var still_dstate := 0
	var still_weak := 0
	for i in chorus_paths.size():
		if dv_post.has(chorus_paths[i]):
			still_dstate += 1
		if weaks[i] != null and weaks[i].get_ref() != null:
			still_weak += 1
	_check(cards_live and evicted_on_park and still_dstate == 0 and still_weak == 0,
		"park while live evicts oldest of 4 factions and reset_encounter releases returned card WeakRefs (live=%s evicted=%s dstate=%d weak=%d)" % [
			str(cards_live), str(evicted_on_park), still_dstate, still_weak])
	fake_stage.free()
	fx.release(false)
	fx.free()
	STATIC_CACHES.clear_all()


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 90.0, 120.0), Vector3.ZERO)

	_test_prefetch_and_fetch_roundtrip()
	await _test_residency_across_teardown(world, cam)
	await _test_faction_and_loadout_scoping(world, cam)
	await _test_sliced_async_warmup(world, cam)
	_test_lru_eviction_and_budget()
	_test_vram_format_accounting_and_defaults()
	await _test_stage_reuse_eviction_releases_textures(world, cam)
	await _test_park_while_live_releases_on_reset(world, cam)
	await _test_glasswright_star_eviction_and_stage_invariant(world, cam)
	_test_eviction_seeded_differential()
	_test_dictionary_ship_entries(world, cam)
	_test_encounter_state_reset_and_shutdown(world, cam)

	world.free()
	STATIC_CACHES.clear_all()
	print("fx_atlas_residency_check: %s (%d checks, %d failures)" % [
		"PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
