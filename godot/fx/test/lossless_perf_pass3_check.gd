extends SceneTree
# Issue 4041 (Pass 3A): verify weapon- & faction-scoped lw_* atlas warmup, kept-stage delta warmup,
# dense-hull main-thread raycast removal, hull_debris band_y pose stripping, and VS_LOSSLESS_PERF3=0 revert.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const BOOK := preload("res://fx/layers/book.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const HD := preload("res://world/hull_debris.gd")
const VIEW := preload("res://render/ship_view.gd")
const CACHE := HD.CACHE
const STATIC_CACHES := preload("res://render/static_caches.gd")
const SWITCH := "VS_LOSSLESS_PERF3"

const FACTION_WEAPONS := {
	"voidsworn": [
		["battery", "autocannon"], ["battery", "battery"], ["battery", "hbattery"],
		["battery", "turret"], ["flak", "flak"], ["lance", "lance"], ["torp", "torp"], ["torp", "ram"],
	],
	"corsair": [
		["battery", "autocannon"], ["battery", "turret"], ["battery", "scatter"],
		["flak", "flak"], ["torp", "torp"], ["torp", "htorp"], ["torp", "ram"],
	],
	"hegemony": [
		["battery", "laser"], ["battery", "turbo"], ["battery", "hturbo"],
		["flak", "flak"], ["lance", "ion"], ["torp", "torp"], ["torp", "ram"],
	],
	"chorus": [
		["bio", "bioplasma"], ["bio", "tendril"], ["flak", "spores"],
		["sq", "sporeb"], ["torp", "torp"], ["torp", "ram"],
	],
	"ithar": [
		["battery", "shard"], ["battery", "turret"], ["flak", "flak"],
		["lance", "pulsar"], ["torp", "startorp"], ["torp", "ram"],
	],
	"deathless": [
		["gauss", "gauss"], ["gauss", "nlance"], ["lance", "doom"],
		["flak", "flak"], ["flak", "gsentry"], ["torp", "torp"], ["torp", "ram"],
	],
}

var failures := 0


class CountingHull extends HULL:
	var calls := 0

	func ray(from: Vector3, dir: Vector3) -> Dictionary:
		calls += 1
		return super.ray(from, dir)


func _init() -> void:
	GUARD.arm(self, "lossless_perf_pass3_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _lw_cached_paths(fx) -> Array:
	var cache: Dictionary = fx.dstate.get("weapon_atlases", {})
	var out: Array = []
	for path in cache.keys():
		var s := str(path)
		if s.begins_with(BOOK.DIR + "lw_") and cache[path] is Texture2D:
			out.append(s)
	out.sort()
	return out


func _has_kind_cached(fx, kind: String) -> bool:
	var cache: Dictionary = fx.dstate.get("weapon_atlases", {})
	for ch in ["color", "flow", "thickness"]:
		var path: String = BOOK.DIR + kind + "/" + kind + "_" + ch + ".png"
		if not (cache.get(path) is Texture2D):
			return false
	return true


func _make_box_ship(world: Node3D, fx, id: String, faction: String, at: Vector3, shielded: bool,
		dense_tris := 0, loadout: Array = []) -> Variant:
	var body := Node3D.new()
	world.add_child(body)
	body.position = at
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(15.0, 2.4, 5.0)
	box.subdivide_width = 8
	box.subdivide_depth = 3
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	mi.mesh = mesh
	body.add_child(mi)
	var hull := CountingHull.new()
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
	fx.add_ship(id, body, info)
	if dense_tris > 0:
		hull.tri_count = dense_tris
	hull.calls = 0
	return fx.ship(id)


func _step_fx(fx, seconds: float, dt := 0.05) -> void:
	var n := maxi(1, int(ceil(seconds / dt)))
	for _i in n:
		fx.step(dt)


func _check_recipe_coverage() -> void:
	var recipes := ProjectSettings.globalize_path("res://").path_join("../tools/blender/vfx/weapon_layers").simplify_path()
	var d := DirAccess.open(recipes)
	if d == null:
		_check(false, "open weapon_layers recipe folder")
		return
	var re := RegEx.create_from_string("(?m)^\\s*'(lw_[a-z0-9_]+)'\\s*:")
	var unknown: Array = []
	var total := 0
	for f in d.get_files():
		if f.ends_with(".py") and f != "common.py":
			for m in re.search_all(FileAccess.get_file_as_string(recipes.path_join(f))):
				var kind := m.get_string(1)
				total += 1
				if not BOOK.RETIRED_KINDS.has(kind) and not BOOK.KNOWN_ACTIVE_KINDS.has(kind):
					unknown.append(kind)
	_check(total > 0 and unknown.is_empty(),
		"all %d recipe lw_* kinds are classified in book.gd (unclassified=%s)" % [total, str(unknown)])


func _check_two_faction_pair(pair: Array, full_count: int) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 90.0, 120.0), Vector3.ZERO)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max", "shake": 0.0, "seed": 4041, "director": false})
	fx.warmup_batch = 0
	var f0: String = pair[0]
	var f1: String = pair[1]
	var s0 = _make_box_ship(world, fx, "s0", f0, Vector3(-28.0, 0.0, 0.0), f0 in BOOK.SHIELDED_FACTIONS, 0, FACTION_WEAPONS[f0])
	var s1 = _make_box_ship(world, fx, "s1", f1, Vector3(28.0, 0.0, 0.0), f1 in BOOK.SHIELDED_FACTIONS, 0, FACTION_WEAPONS[f1])
	HULL.reset_late()
	await fx.warmup(cam, 0)
	var pre_lw := _lw_cached_paths(fx)
	var retired_loaded: Array = []
	for kind in BOOK.RETIRED_KINDS.keys():
		if _has_kind_cached(fx, str(kind)):
			retired_loaded.append(kind)
	_check(pre_lw.size() > 0 and pre_lw.size() < full_count and retired_loaded.is_empty(),
		"%s+%s warms strict subset (%d/%d lw atlases, retired=%s)" % [f0, f1, pre_lw.size(), full_count, str(retired_loaded)])

	# Exercise every weapon in both factions against shielded + unshielded targets, misses, crits, standalone hits, shield breaks and deaths.
	var max_done := 0.0
	for pair_dir in [[s0, s1, f0], [s1, s0, f1]]:
		var atk = pair_dir[0]
		var def = pair_dir[1]
		var afac: String = pair_dir[2]
		for row in FACTION_WEAPONS[afac]:
			var wkind: String = row[0]
			var wid: String = row[1]
			var hits := [
				{"shield": 4.0, "hull": 0.0, "section": "mid", "crit": false},
				{"shield": 4.0, "hull": 12.0, "section": "prow", "crit": true},
				{"shield": 0.0, "hull": 14.0, "section": "eng", "crit": true},
			]
			var res: Dictionary = fx.volley(atk.id, wkind, def.id, {
				"weapon_id": wid,
				"shots": [true, true, true, false],
				"hits": hits,
				"break_k": 1 if def.shielded else -1,
			})
			max_done = maxf(max_done, float(res.get("done", 0.0)))
		if def.shielded:
			fx.shield_break(def.id, 0)
		fx.standalone_hit(def.id, {"hull": 6.0, "shield": 0.0, "section": "mid"}, atk.to_world(atk.hull.c), false)
		fx.standalone_hit(def.id, {"hull": 4.0, "shield": 0.0, "section": "mid", "shield_short": true}, atk.to_world(atk.hull.c), false)

	_step_fx(fx, max_done + 2.0, 0.05)
	fx.death(s0.id, "blast")
	fx.death(s1.id, "flay")
	_step_fx(fx, 1.5, 0.05)

	var post_lw := _lw_cached_paths(fx)
	var uncached: Array = []
	for p in post_lw:
		if not (p in pre_lw):
			uncached.append(p)
	var missing: Dictionary = fx.dstate.get("lw_missing", {})
	_check(missing.is_empty() and uncached.is_empty(),
		"%s+%s combat+death has zero lw_missing (%s) and zero uncached lw loads (%s)" % [f0, f1, str(missing.keys()), str(uncached.slice(0, 4))])
	_check(fx.late_shader_count() == 0, "%s+%s produces zero late shaders (%d)" % [f0, f1, fx.late_shader_count()])

	fx.release(false)
	world.free()
	FX.clear_static()


func _check_empty_delta_and_revert() -> int:
	var old_split := OS.get_environment("VS_LAYER_SPLIT")
	OS.set_environment("VS_LAYER_SPLIT", "")
	LAYERS.reset()
	var full_paths := BOOK.warm_paths()
	var full_count := full_paths.size()
	_check(full_count == 111, "empty null-fx gallery warm_paths returns all 111 lw_* atlases (got %d)" % full_count)

	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 90.0, 120.0), Vector3.ZERO)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max", "shake": 0.0, "seed": 4041, "director": false})
	fx.warmup_batch = 0

	var empty_paths := BOOK.warm_paths(fx)
	_check(empty_paths.size() == full_count, "empty-roster fx warm_paths returns all %d lw_* atlases (got %d)" % [full_count, empty_paths.size()])

	# Kept-stage warmup_delta: Battle 1 (voidsworn + corsair) -> Battle 2 adds ithar -> Battle 3 adds gauss refit.
	_make_box_ship(world, fx, "v0", "voidsworn", Vector3(-25.0, 0.0, 0.0), true)
	_make_box_ship(world, fx, "c0", "corsair", Vector3(25.0, 0.0, 0.0), true)
	HULL.reset_late()
	await fx.warmup(cam, 0)
	var b1_lw := _lw_cached_paths(fx)
	_check(b1_lw.size() < full_count and not _has_kind_cached(fx, "lw_body_core_star")
		and not _has_kind_cached(fx, "lw_muzzle_release_star") and not _has_kind_cached(fx, "lw_muzzle_coil_gauss"),
		"Battle 1 voidsworn+corsair skips ithar star and deathless gauss atlases (%d/%d)" % [b1_lw.size(), full_count])

	await fx.warmup_delta(cam, {"factions": ["ithar"]}, 0)
	_check(_has_kind_cached(fx, "lw_body_core_star") and _has_kind_cached(fx, "lw_body_glints_star")
		and _has_kind_cached(fx, "lw_trail_wake_star") and _has_kind_cached(fx, "lw_muzzle_release_star")
		and _has_kind_cached(fx, "lw_impact_fracture_star") and _has_kind_cached(fx, "lw_shield_arc_star")
		and _has_kind_cached(fx, "lw_impact_glints") and not _has_kind_cached(fx, "lw_muzzle_coil_gauss"),
		"kept-stage warmup_delta preloads arriving ithar lw_* atlases without pulling gauss")
	_check(fx.late_shader_count() == 0, "kept-stage ithar warmup_delta has zero late shaders")

	await fx.warmup_delta(cam, {"loadout": [["voidsworn", "gauss", "gauss"]]}, 0)
	_check(_has_kind_cached(fx, "lw_muzzle_coil_gauss") and _has_kind_cached(fx, "lw_muzzle_flash_gauss")
		and _has_kind_cached(fx, "lw_impact_gauss_jet") and _has_kind_cached(fx, "lw_impact_threads_gauss"),
		"kept-stage warmup_delta preloads arriving gauss refit loadout atlases")
	_check(fx.late_shader_count() == 0, "kept-stage loadout warmup_delta has zero late shaders")

	# Revert switch VS_LOSSLESS_PERF3=0 restores full baseline gallery even with populated ships.
	OS.set_environment(SWITCH, "0")
	_check(not BOOK.lossless_perf3() and not WEAP.lossless_perf3(), "VS_LOSSLESS_PERF3=0 disables Pass 3A helpers")
	var baseline_paths := BOOK.warm_paths(fx)
	_check(baseline_paths.size() == full_count,
		"VS_LOSSLESS_PERF3=0 reverts warm_paths(fx) to full %d atlases (got %d)" % [full_count, baseline_paths.size()])
	OS.unset_environment(SWITCH)

	fx.release(false)
	world.free()
	OS.set_environment("VS_LAYER_SPLIT", old_split)
	LAYERS.reset()
	FX.clear_static()
	return full_count


func _skin_index(hull, lp: Vector3) -> int:
	for i in hull.sp.size():
		if (hull.sp[i] as Vector3).distance_to(lp) < 0.001:
			return i
	return -1


func _check_dense_hull_hits() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0, "seed": 4041, "director": false})
	var atk = _make_box_ship(world, fx, "atk", "deathless", Vector3(0.0, 0.0, -45.0), false, 250000)
	var tgt = _make_box_ship(world, fx, "tgt", "ithar", Vector3.ZERO, false, 250000)
	var hit := {"shield": 0.0, "hull": 12.0, "section": "mid", "crit": false}

	# Pass 3A ON: zero main-thread TriangleMesh ray() calls on dense hull across target aim, beam crawl, ion crawl & gauss exit.
	OS.unset_environment(SWITCH)
	var volley_rays := 0
	for row in [["lance", "lance"], ["lance", "ion"], ["gauss", "gauss"], ["gauss", "nlance"], ["lance", "doom"]]:
		var inv: Transform3D = tgt.xf().affine_inverse()
		var from_local: Vector3 = inv * atk.to_world(atk.hull.c)
		atk.hull.calls = 0
		tgt.hull.calls = 0
		var res: Dictionary = fx.volley(atk.id, row[0], tgt.id, {"weapon_id": row[1], "shots": [true, true], "hits": [hit, hit]})
		volley_rays += atk.hull.calls + tgt.hull.calls
		var pts: Array = res.get("points", [])
		_check(pts.size() == 2, "dense %s volley produced 2 hit points" % row[1])
		for pt in pts:
			var lp: Vector3 = inv * (pt as Vector3)
			var idx := _skin_index(tgt.hull, lp)
			_check(idx >= 0 and (tgt.hull.sn[idx] as Vector3).dot(from_local - lp) > 0.0,
				"dense %s hit sits on facing pre-sampled hull skin" % row[1])
	_check(volley_rays == 0, "dense exact-weapon volleys use zero main-thread hull.ray() calls (got %d)" % volley_rays)

	# Direct heavy-beam crawl check (_beam_burn): zero ray() calls across all steps.
	var entry_lp := Vector3(0.0, 0.0, -2.5)
	var entry_ln := Vector3(0.0, 0.0, -1.0)
	var tg_beam := {"lp": entry_lp, "ln": entry_ln, "surface_frame": tgt.xf(), "p": tgt.xf() * entry_lp, "n": entry_ln}
	tgt.hull.calls = 0
	WEAP._beam_burn(fx, "lance", tgt, tg_beam, fx.now, 0.7, Color(1.0, 0.6, 0.2), 1.0, 3, Vector3(0.0, 0.0, 1.0))
	_check(tgt.hull.calls == 0, "dense heavy _beam_burn uses zero main-thread hull.ray() calls (got %d)" % tgt.hull.calls)

	# Direct gauss exit-wound check: entry on -Z face, slug traveling +Z -> far-side exit sits on +Z hull skin.
	var tg_gauss := {"lp": entry_lp, "ln": entry_ln, "surface_frame": tgt.xf(), "p": tgt.xf() * entry_lp, "n": entry_ln}
	tgt.hull.calls = 0
	WEAP._gauss_punch(fx, tgt, tg_gauss, fx.now, Vector3(0.0, 0.0, 1.0), Color(0.7, 0.6, 1.0), 1.0, 3)
	var gauss_rays: int = tgt.hull.calls
	var ex: Variant = tg_gauss.get("exit")
	var exit_ok := ex is Dictionary and _skin_index(tgt.hull, ex["lp"] as Vector3) >= 0 \
		and ((ex["lp"] as Vector3) - entry_lp).dot(Vector3(0.0, 0.0, 1.0)) > 0.05 \
		and (ex["ln"] as Vector3).dot(Vector3(0.0, 0.0, 1.0)) > 0.05
	_check(exit_ok and gauss_rays == 0, "dense gauss exit wound lands on far-side hull skin with zero ray() calls (got %d)" % gauss_rays)

	# Direct ion crawl check: clear earlier scheduled volley ribbons so we count only this crawl's 2-3 threads.
	fx._later.clear()
	var rib_before: int = fx.pools["rib"].emitted
	tgt.hull.calls = 0
	WEAP._ion_crawl(fx, tgt, {"p": tgt.to_world(Vector3(0.0, 1.2, 0.0)), "n": Vector3.UP}, fx.now, Color(0.5, 0.8, 1.0), 1.0)
	var ion_rays: int = tgt.hull.calls
	_step_fx(fx, 0.45, 0.05)
	var rib_delta: int = fx.pools["rib"].emitted - rib_before
	_check(rib_delta >= 2 and rib_delta <= 3 and ion_rays == 0,
		"dense ion crawl emits %d threads with zero ray() calls (got %d)" % [rib_delta, ion_rays])

	# Pass 3A OFF (VS_LOSSLESS_PERF3=0): reverts to baseline ray() path on all four sites.
	OS.set_environment(SWITCH, "0")
	tgt.hull.calls = 0
	fx.volley(atk.id, "lance", tgt.id, {"weapon_id": "lance", "shots": [true], "hits": [hit]})
	var off_volley_rays: int = tgt.hull.calls
	tgt.hull.calls = 0
	WEAP._beam_burn(fx, "lance", tgt, {"lp": entry_lp, "ln": entry_ln, "surface_frame": tgt.xf(), "p": tgt.xf() * entry_lp, "n": entry_ln},
		fx.now, 0.7, Color(1.0, 0.6, 0.2), 1.0, 3, Vector3(0.0, 0.0, 1.0))
	var off_beam_rays: int = tgt.hull.calls
	tgt.hull.calls = 0
	WEAP._gauss_punch(fx, tgt, {"lp": entry_lp, "ln": entry_ln, "surface_frame": tgt.xf(), "p": tgt.xf() * entry_lp, "n": entry_ln},
		fx.now, Vector3(0.0, 0.0, 1.0), Color(0.7, 0.6, 1.0), 1.0, 3)
	var off_gauss_rays: int = tgt.hull.calls
	tgt.hull.calls = 0
	WEAP._ion_crawl(fx, tgt, {"p": tgt.to_world(Vector3(0.0, 1.2, 0.0)), "n": Vector3.UP}, fx.now, Color(0.5, 0.8, 1.0), 1.0)
	var off_ion_rays: int = tgt.hull.calls
	_check(off_volley_rays > 0 and off_beam_rays > 0 and off_gauss_rays > 0 and off_ion_rays > 0,
		"VS_LOSSLESS_PERF3=0 reverts all 4 sites to baseline Tg.hull.ray() (volley=%d, beam=%d, gauss=%d, ion=%d)" % [
			off_volley_rays, off_beam_rays, off_gauss_rays, off_ion_rays])
	OS.unset_environment(SWITCH)

	fx.release(false)
	world.free()
	FX.clear_static()


func _worker_cut(sources: Array) -> Array:
	var chunks := []
	var task := WorkerThreadPool.add_task(func(): chunks.append_array(HD.cut(sources)))
	WorkerThreadPool.wait_for_task_completion(task)
	return chunks


func _check_debris_band_y() -> void:
	_check(HD.ROUTE == "hull_debris_v4", "hull_debris ROUTE bumped to hull_debris_v4 (got %s)" % HD.ROUTE)
	var scratch := OS.get_temp_dir().path_join("lossless4041_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.dir_exists_absolute(scratch) or DirAccess.make_dir_absolute(scratch) != OK:
		_check(false, "claim private debris scratch folder")
		return
	CACHE.directory = scratch
	OS.unset_environment("VS_DEATH_CUT_DISK")
	OS.unset_environment("VS_LOSSLESS_PERF2")
	OS.unset_environment(SWITCH)
	HD.clear_static()

	var ship := VIEW.new()
	root.add_child(ship)
	ship.set_process(false)
	ship.fac = "corsair"
	ship.hull_source = "ships"
	ship.hull_pivot = Node3D.new()
	ship.add_child(ship.hull_pivot)
	ship.hull = Node3D.new()
	ship.hull_pivot.add_child(ship.hull)
	ship.hull_basis = Basis.from_scale(Vector3(3.0, 1.0, 1.0))
	ship.hull_base = Vector3(0.5, 1.0, 0.0)
	ship.band_y = 0.0
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file("res://render/test/fixtures/T560_fx/T560_fx.glb", state) != OK:
		_check(false, "load T560 fixture hull")
		ship.free()
		DirAccess.remove_absolute(scratch)
		CACHE.directory = CACHE.DIRECTORY
		return
	var mount := doc.generate_scene(state) as Node3D
	ship.hull.add_child(mount)
	ship._collect(ship.hull)
	ship.hull.transform = Transform3D(ship.hull_basis, ship.hull_base)

	var at_zero := HD.gather([ship])
	var cold := _worker_cut(at_zero)
	var helpers = HD.DEATH.take_cut_helper_ids()
	if helpers != null:
		for id in helpers:
			WorkerThreadPool.wait_for_task_completion(id)
	_check(not cold.is_empty() and HD._cache.size() == 1, "band_y=0.0 hull cut cached")
	var kept_key: String = str(HD._cache.keys()[0]) if HD._cache.size() == 1 else ""
	var kept_chunks: Array = HD._cache.values()[0] if HD._cache.size() == 1 else []

	# Shift elevation band to 2.5 (same as battle.gd altitude staging via ship.set_band(2.5)).
	ship.set_band(2.5)
	_check(is_equal_approx(ship.band_y, 2.5) and is_equal_approx(ship.hull_base.y, 3.5), "set_band shifts hull_base.y by band_y")
	var at_band := HD.gather([ship])
	_check((at_band[0].surfs[0].xf as Transform3D).is_equal_approx(at_zero[0].surfs[0].xf as Transform3D),
		"hull_debris _mesh_pose produces identical transform across band_y 0.0 vs 2.5")
	CACHE.reset_counts()
	var warm := _worker_cut(at_band)
	_check(warm == cold and HD._cache.size() == 1 and CACHE.count("reads") == 0
		and not kept_chunks.is_empty() and is_same(warm[0].surfs[0].arrays, kept_chunks[0].surfs[0].arrays),
		"band_y=2.5 hits exact memory debris cache key without recutting")

	# VS_LOSSLESS_PERF3=0 reverts _mesh_pose to raw hull_base (includes band_y).
	OS.set_environment(SWITCH, "0")
	var reverted := HD.gather([ship])
	var dy: float = (reverted[0].surfs[0].xf as Transform3D).origin.y - (at_zero[0].surfs[0].xf as Transform3D).origin.y
	_check(is_equal_approx(dy, 2.5), "VS_LOSSLESS_PERF3=0 reverts _mesh_pose to include band_y (dy=%.2f)" % dy)
	OS.unset_environment(SWITCH)

	var keys_to_clean := HD._cache.keys()
	ship.free()
	STATIC_CACHES.clear_all()
	var dir := DirAccess.open(scratch)
	if dir != null:
		for key in keys_to_clean:
			var fname := str(key) + ".bin"
			if dir.file_exists(fname) and not dir.is_link(fname):
				dir.remove(fname)
		if not kept_key.is_empty():
			var kf := kept_key + ".bin"
			if dir.file_exists(kf) and not dir.is_link(kf):
				dir.remove(kf)
	CACHE.directory = CACHE.DIRECTORY
	CACHE.cache_limit = CACHE.MAX_CACHE_BYTES
	dir = null
	_check(DirAccess.remove_absolute(scratch) == OK, "removed private debris scratch folder")


func _run() -> void:
	OS.unset_environment(SWITCH)
	_check_recipe_coverage()
	var full_count := await _check_empty_delta_and_revert()
	for pair in [["voidsworn", "corsair"], ["hegemony", "chorus"], ["ithar", "deathless"]]:
		await _check_two_faction_pair(pair, full_count)
	_check_dense_hull_hits()
	_check_debris_band_y()
	OS.unset_environment(SWITCH)
	STATIC_CACHES.clear_all()
	print("lossless perf pass3 failures=%d" % failures)
	quit(1 if failures else 0)
