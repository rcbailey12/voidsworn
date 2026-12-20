extends SceneTree

# Issue 4109 (Wave 6A): regression and microbenchmark check for GPU-instanced combat flipbook batching
# (foreground + background wgas + unattached CombatBatch), zero-shader-swap wburst pooling,
# POOLS.Pictures prewarming and uniform-churn reduction, pooled attached combat VFX and core bursts,
# static pilot scrap mesh cache + off-thread WorkerThreadPool scrap painting (completion + mid-flight cancel),
# power_down material caching parity, and complete ENCOUNTER_STATE leak closure.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const DEATH := preload("res://fx/fx_death.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const FLIPS := preload("res://fx/fx_flipbook_batch.gd")
const CORE := preload("res://fx/layers/core.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const DT := 1.0 / 60.0

class EngineErrorSink extends Logger:
	var errors: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING:
			return
		errors.append("%s:%d %s: %s (%s)" % [file, line, function, rationale, code])


var failures := 0
var checks := 0
var sink := EngineErrorSink.new()


func _init() -> void:
	GUARD.arm(self, "combat_vfx_batch_perf_check", 180.0)
	OS.add_logger(sink)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok:
		failures += 1


func _shader_f(mat: ShaderMaterial, param: String, fallback := 0.0) -> float:
	if mat == null:
		return fallback
	var v: Variant = mat.get_shader_parameter(param)
	return fallback if v == null else float(v)


func _make_textured_mat(color: Color) -> StandardMaterial3D:
	var img := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(color)
	var tex := ImageTexture.create_from_image(img)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.albedo_texture = tex
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_texture = tex
	return mat


func _add_ship(world: Node3D, fx: FX, id: String, faction: String, cls: String, pos: Vector3,
		mat: Material = null, mesh_count := 1):
	var body := Node3D.new()
	world.add_child(body)
	body.position = pos
	var meshes: Array = []
	var box := BoxMesh.new()
	box.size = Vector3(18.0, 3.5, 5.5)
	box.subdivide_width = 8
	box.subdivide_height = 2
	box.subdivide_depth = 3
	var src_mat := mat if mat != null else _make_textured_mat(Color(0.55, 0.62, 0.70))
	for i in mesh_count:
		var mi := MeshInstance3D.new()
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		am.surface_set_material(0, src_mat)
		mi.mesh = am
		if i == mesh_count - 1 and mesh_count >= 3:
			mi.position = Vector3(2.0, 0.5, 0.0)
		body.add_child(mi)
		meshes.append(mi)
	fx.add_ship(id, body, {
		"faction": faction,
		"cls": cls,
		"size": 1.0,
		"meshes": meshes,
		"cut_on_arrival": false,
		"shielded": false,
	})
	return fx.ship(id)


func _test_batching_burst_and_prewarm(world: Node3D, cam: Camera3D) -> void:
	HULL.pause_late_watch()
	HULL.reset_late()
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max", "shake": 0.0, "seed": 4109, "director": true})
	fx.warmup_batch = 0

	var ships_holder := Node3D.new()
	world.add_child(ships_holder)
	_add_ship(ships_holder, fx, "s0", "sunward", "Cruiser", Vector3(-30.0, 0.0, 0.0))
	_add_ship(ships_holder, fx, "s1", "hullbreakers", "Cruiser", Vector3(30.0, 0.0, 0.0))
	_add_ship(ships_holder, fx, "s2", "meridian", "Cruiser", Vector3(-80.0, 0.0, 60.0))
	_add_ship(ships_holder, fx, "s3", "sunward", "Cruiser", Vector3(80.0, 0.0, 60.0))
	_add_ship(ships_holder, fx, "s4", "hullbreakers", "Cruiser", Vector3(-80.0, 0.0, -60.0))
	_add_ship(ships_holder, fx, "s5", "meridian", "Cruiser", Vector3(80.0, 0.0, -60.0))

	await fx.warmup(cam, 0)
	_check(fx.warmed and HULL.late_shader_count() == 0,
		"warmup completes with prewarmed picture banks and CombatBatch with 0 late shaders (late=%d)" % HULL.late_shader_count())

	var pics := fx.pictures()
	_check(pics.free_count() >= 40, "prewarm populates hot picture banks (free=%d)" % pics.free_count())

	# Verify CombatBatch shaders compile cleanly from both VOLUMETRIC and EMISSIVE sources.
	var mix_code := FLIPS.CombatBatch.batched_code(COMBAT_VFX.SHADER_VOLUMETRIC, "mix", false)
	var add_code := FLIPS.CombatBatch.batched_code(COMBAT_VFX.SHADER_EMISSIVE, "add", false)
	_check(not mix_code.is_empty() and mix_code.contains("INSTANCE_CUSTOM")
		and not add_code.is_empty() and add_code.contains("INSTANCE_CUSTOM"),
		"CombatBatch transforms both SHADER_VOLUMETRIC and SHADER_EMISSIVE cleanly")

	# Register 5 simultaneous volleys so foreground + background multi-volley batching activates.
	fx.director.note_volley(fx.now, "s0", "s1")
	fx.director.note_volley(fx.now, "s2", "s3")
	fx.director.note_volley(fx.now, "s4", "s5")
	fx.director.note_volley(fx.now, "s1", "s0")
	fx.director.note_volley(fx.now, "s3", "s2")
	fx.step(DT)

	# 1. Foreground (key shot at s0) AND background (at s2) wgas both batch into FLIPS (cap 256).
	var fb_muzzle = WEAP._flip_batch(fx, "muzzle")
	_check(fb_muzzle != null and fb_muzzle.ok and fb_muzzle.cap == 256,
		"weapon flipbook batch expands ring capacity to 256 (cap=%d)" % (fb_muzzle.cap if fb_muzzle != null else -1))
	var em0: int = fb_muzzle.emitted
	WEAP._weapon_gas(fx, Vector3(-30.0, 0.0, 0.0), Vector3.RIGHT, fx.now, 2.0, "muzzle", 0.3, Color.ORANGE, 1.2)
	WEAP._weapon_gas(fx, Vector3(-80.0, 0.0, 60.0), Vector3.RIGHT, fx.now, 2.0, "muzzle", 0.3, Color.ORANGE, 1.2)
	_check(fb_muzzle.emitted == em0 + 2 and fb_muzzle.live(fx.now) >= 2 and fb_muzzle.node.visible,
		"multi-volley foreground and background wgas both batch through MultiMesh (delta=%d)" % (fb_muzzle.emitted - em0))

	# 2. Unattached non-conformal combat VFX batches into CombatBatch during multi-volley salvos.
	var cb_key := "combat_vfx|wpn_muzzle_flash_heavy"
	var cb_before: int = int(fx.flip_batches[cb_key].emitted) if fx.flip_batches.has(cb_key) else 0
	COMBAT_VFX.heavy_muzzle(fx, Vector3(-30.0, 0.0, 0.0), Vector3.RIGHT, fx.now, Color.ORANGE, 1.0, 3, fx.ship("s0"))
	COMBAT_VFX.heavy_muzzle(fx, Vector3(-80.0, 0.0, 60.0), Vector3.RIGHT, fx.now, Color.ORANGE, 1.0, 3, fx.ship("s2"))
	fx.step(DT)
	var cb_after: int = int(fx.flip_batches[cb_key].emitted) if fx.flip_batches.has(cb_key) else 0
	_check(cb_after >= cb_before + 2,
		"multi-volley unattached heavy_muzzle batches into CombatBatch MultiMesh (%d -> %d)" % [cb_before, cb_after])

	# 2b. Multi-volley _burst() routes eligible bursts onto MultiMesh FLIPS batches with exact material parity.
	var burst_specs := [
		["wburst|flash|flash", "flash", 4.5, 16.0, 1.0],
		["wburst|flash", "flash", 2.0, 0.0, 1.0],
		["wburst|vent", "vent", 1.0, 0.0, 2.5],
		["wburst|cool", "cool", 0.6, 0.0, 1.0],
	]
	var b_before := {}
	for row in burst_specs:
		var bk := String(row[0])
		_check(fx.flip_batches.has(bk) and fx.flip_batches[bk].ok and fx.flip_batches[bk].cap == 256,
			"warmup prebuilds burst MultiMesh batch %s (cap 256)" % bk)
		b_before[bk] = int(fx.flip_batches[bk].emitted) if fx.flip_batches.has(bk) else -1
	var vis_burst_pics_before := 0
	for c in fx.get_children():
		if c is MeshInstance3D and c.visible and String(c.name).begins_with("fx_weapon_"):
			vis_burst_pics_before += 1
	for row in burst_specs:
		WEAP._burst(fx, Vector3(-30.0, 0.0, 0.0), Vector3.RIGHT, fx.now, 1.4, String(row[1]), 0.22,
			Color(1.0, 0.7, 0.3), float(row[2]), float(row[3]), Vector3.ZERO, 0.9, float(row[4]), true, false)
	var vis_burst_pics_after := 0
	for c in fx.get_children():
		if c is MeshInstance3D and c.visible and String(c.name).begins_with("fx_weapon_"):
			vis_burst_pics_after += 1
	var all_bursts_batched := vis_burst_pics_after == vis_burst_pics_before
	for row in burst_specs:
		var bk := String(row[0])
		var bb = fx.flip_batches.get(bk)
		if bb == null or int(bb.emitted) != int(b_before[bk]) + 1 or not bb.node.visible or bb.live(fx.now) < 1:
			all_bursts_batched = false
	_check(all_bursts_batched,
		"multi-volley _burst() routes flash/low-flash/vent/cool onto MultiMesh FLIPS batches without standalone pictures")
	var bf_mat := (fx.flip_batches["wburst|flash|flash"].node.material_override as ShaderMaterial)
	var bv_mat := (fx.flip_batches["wburst|vent"].node.material_override as ShaderMaterial)
	var bc_mat := (fx.flip_batches["wburst|cool"].node.material_override as ShaderMaterial)
	_check(is_equal_approx(_shader_f(bf_mat, "plasma"), 1.0)
		and is_equal_approx(_shader_f(bf_mat, "hot"), 0.0)
		and is_equal_approx(_shader_f(bf_mat, "calm_intensity"), WEAP.SOFT_FLASH_POWER)
		and is_equal_approx(_shader_f(bv_mat, "plasma"), 0.0)
		and is_equal_approx(_shader_f(bv_mat, "vent"), 1.0)
		and is_equal_approx(_shader_f(bv_mat, "hot"), 0.0)
		and is_equal_approx(_shader_f(bc_mat, "plasma"), 0.0)
		and is_equal_approx(_shader_f(bc_mat, "vent"), 0.0)
		and is_equal_approx(_shader_f(bc_mat, "hot"), 0.0),
		"burst MultiMesh batches preserve exact plasma, vent, hot, and calm_intensity parameters")

	# 2c. Shared non-batched template material immutability across FLIPS (gas + burst), ROUTE_BAKED, and CombatBatch.
	var wgas_tpl := WEAP._weapon_gas_material(fx, "muzzle")
	var wgas_orig_sh := wgas_tpl.shader
	var probe_wgas := FLIPS.new(fx, "probe_wgas", 8, WEAP._weapon_shader_code(fx), wgas_tpl)
	_check(probe_wgas.ok and wgas_tpl.shader == wgas_orig_sh
		and probe_wgas.node.material_override != wgas_tpl
		and (probe_wgas.node.material_override as ShaderMaterial).shader != wgas_orig_sh,
		"FLIPS.new duplicates wgas template material and leaves original .shader untouched")
	if is_instance_valid(probe_wgas.node):
		probe_wgas.node.free()

	var wburst_tpl := WEAP._weapon_burst_material(fx, "flash")
	var wburst_orig_sh := wburst_tpl.shader
	var probe_wburst := FLIPS.new(fx, "probe_wburst", 8, WEAP._weapon_shader_code(fx), wburst_tpl, false)
	_check(probe_wburst.ok and wburst_tpl.shader == wburst_orig_sh
		and probe_wburst.node.material_override != wburst_tpl
		and (probe_wburst.node.material_override as ShaderMaterial).shader != wburst_orig_sh
		and is_equal_approx(_shader_f(probe_wburst.node.material_override as ShaderMaterial, "hot"), 0.0),
		"FLIPS.new duplicates wburst template material, preserves .shader, and keeps hot=0.0")
	if is_instance_valid(probe_wburst.node):
		probe_wburst.node.free()

	var routed_tpl := WEAP._weapon_burst_material(fx, "flash")
	routed_tpl.set_meta("route", true)
	var probe_routed := FLIPS.new(fx, "probe_routed", 8, WEAP._weapon_shader_code(fx), routed_tpl, false)
	_check(not probe_routed.ok and routed_tpl.shader == wburst_orig_sh,
		"FLIPS.new checks has_meta('route') before duplicating and leaves routed template untouched")

	var cv_tpl := COMBAT_VFX.material(fx, "wpn_muzzle_flash_heavy")
	var cv_orig_sh := cv_tpl.shader
	var probe_cv := FLIPS.CombatBatch.new(fx, "probe_cv", 8, COMBAT_VFX.SHADER_VOLUMETRIC, "mix", cv_tpl)
	_check(probe_cv.ok and cv_tpl.shader == cv_orig_sh
		and probe_cv.node.material_override != cv_tpl
		and (probe_cv.node.material_override as ShaderMaterial).shader != cv_orig_sh,
		"CombatBatch.new duplicates template material and leaves original .shader untouched")
	if is_instance_valid(probe_cv.node):
		probe_cv.node.free()

	# Flush expired multi-volley batches and verify O(1) idle hide before testing solo picture banks.
	fx.now += 2.0
	fx.step(DT)
	_check(not fb_muzzle.node.visible and fb_muzzle.live(fx.now) == 0,
		"expired FLIPS batch slots park and hide idle MultiMesh node")
	_check(not fx.flip_batches[cb_key].node.visible and fx.flip_batches[cb_key].live(fx.now) == 0,
		"expired CombatBatch slots park and hide idle MultiMesh node")
	var all_bursts_hidden := true
	for row in burst_specs:
		var bb = fx.flip_batches[String(row[0])]
		if bb.node.visible or bb.live(fx.now) != 0:
			all_bursts_hidden = false
	_check(all_bursts_hidden, "expired burst MultiMesh batch slots park and hide idle MultiMesh nodes")

	# 3. Solo / non-batched _burst() uses dedicated wburst pool with zero shader swap and exact node naming/uniforms.
	fx.director.reset()
	var want_sh := WEAP._weapon_shader(fx)
	fx.reduce_flashing = true
	WEAP._burst(fx, Vector3(-28.0, 0.0, 0.0), Vector3.RIGHT, fx.now, 1.5, "flash", 0.16, Color(1.0, 0.7, 0.3), 4.5, 16.0)
	WEAP._burst(fx, Vector3(-26.0, 0.0, 0.0), Vector3.RIGHT, fx.now, 1.2, "vent", 0.22, Color(0.9, 0.6, 0.3), 1.0, 0.0)
	var found_flash: MeshInstance3D = null
	var found_vent: MeshInstance3D = null
	for c in fx.get_children():
		if c is MeshInstance3D and c.visible:
			if String(c.name).begins_with("fx_weapon_flash"):
				found_flash = c
			elif String(c.name).begins_with("fx_weapon_vent"):
				found_vent = c
	_check(found_flash != null and found_vent != null,
		"solo _burst preserves exact fx_weapon_flash and fx_weapon_vent node names")
	if found_flash != null and found_vent != null:
		var fm := found_flash.material_override as ShaderMaterial
		var vm := found_vent.material_override as ShaderMaterial
		_check(fm.shader == want_sh and vm.shader == want_sh
			and str(found_flash.get_meta("pic_key")) == "wburst|flash"
			and str(found_vent.get_meta("pic_key")) == "wburst|vent"
			and is_equal_approx(float(fm.get_shader_parameter("soft_flash")), 1.0)
			and is_equal_approx(float(vm.get_shader_parameter("vent_cone")), 1.0),
			"solo _burst uses dedicated wburst pool with pre-bound weapon shader, soft_flash, and vent_cone")
	fx.reduce_flashing = false

	# 4. Prewarmed picture reuse microbenchmark (steady-state solo bursts allocate 0 new pictures).
	# Drain prior burst timers so the bench measures only the 480 bursts.
	fx.now += 1.0
	fx.step(DT)
	var bench_made0 := pics.made
	var bench_reused0 := pics.reused
	var bench_waves := 60
	var t_pool0 := Time.get_ticks_usec()
	for w in bench_waves:
		for k in 8:
			WEAP._burst(fx, Vector3(-20.0 + k, 0.0, 0.0), Vector3.RIGHT, fx.now, 1.0, "flash", 0.05, Color.ORANGE, 2.0, 0.0, Vector3.ZERO, 1.0, 1.0, true, false)
		fx.step(DT)
		fx.now += 0.20
		fx.step(DT)
	var pool_us := Time.get_ticks_usec() - t_pool0
	var delta_made := pics.made - bench_made0
	var delta_reused := pics.reused - bench_reused0

	# Compare against unpooled MeshInstance3D + material allocation baseline for the same count.
	var unpooled_root := Node3D.new()
	world.add_child(unpooled_root)
	var t_unp0 := Time.get_ticks_usec()
	for w in bench_waves:
		var tmp_nodes: Array = []
		for k in 8:
			var mi := MeshInstance3D.new()
			mi.mesh = pics.quad
			mi.material_override = WEAP._weapon_burst_material(fx, "flash")
			unpooled_root.add_child(mi)
			tmp_nodes.append(mi)
		for n in tmp_nodes:
			(n as Node).free()
	var unpooled_us := Time.get_ticks_usec() - t_unp0
	unpooled_root.free()

	_check(delta_made == 0 and delta_reused >= bench_waves * 8,
		"steady-state 480 bursts hit 100%% prewarmed pool reuse (made=%d, reused=%d, pool=%.2f ms vs unpooled=%.2f ms)" % [
			delta_made, delta_reused, pool_us / 1000.0, unpooled_us / 1000.0])
	_check(HULL.late_shader_count() == 0,
		"all batched and pooled combat VFX paths incur 0 late shaders (late=%d)" % HULL.late_shader_count())

	fx.release(false)
	ships_holder.free()
	fx.free()


func _test_pooled_attached_vfx_and_core(world: Node3D, cam: Camera3D) -> void:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "high", "shake": 0.0, "seed": 4110, "director": false})
	fx.warmup_batch = 0
	var holder := Node3D.new()
	world.add_child(holder)
	var target = _add_ship(holder, fx, "tgt", "sunward", "Cruiser", Vector3(10.0, 0.0, 0.0))
	await fx.warmup(cam, 0)

	var pics := fx.pictures()
	var made0 := pics.made
	var reused0 := pics.reused

	# 1. Attached combat VFX (kinetic_impact + energy_impact + breach_plume) reuse pooled nodes and follow moving anchor.
	var hit_p: Vector3 = target.root.global_position + Vector3(-4.0, 1.0, 0.0)
	var response := WEAP._response_for("sunward")
	COMBAT_VFX.kinetic_impact(fx, target, hit_p, Vector3.LEFT, Vector3.LEFT, fx.now, 1.0, 1.2, "shell", Color.ORANGE, true)
	COMBAT_VFX.energy_impact(fx, target, hit_p, Vector3.LEFT, fx.now, 1.0, 2, Color.CYAN, "lance", true)
	COMBAT_VFX.breach_plume(fx, target, hit_p, Vector3.LEFT, fx.now, 1.0, response, true)
	var followers: Array = fx.dstate.get("combat_attached_followers", [])
	_check(followers.size() == 3 and pics.made == made0 and pics.reused >= reused0 + 3,
		"attached combat VFX reuses prewarmed pooled nodes with 0 allocations (followers=%d, made=%d, reused=%d)" % [
			followers.size(), pics.made - made0, pics.reused - reused0])

	var kin_mi := followers[0]["mi"] as MeshInstance3D
	var before_pos := kin_mi.global_position
	var delta_move := Vector3(5.5, 2.0, -3.0)
	target.root.position += delta_move
	fx.step(DT)
	_check(kin_mi.global_position.distance_to(before_pos + delta_move) < 0.01,
		"pooled attached combat VFX tracks moving ship anchor accurately (err=%.4f)" % kin_mi.global_position.distance_to(before_pos + delta_move))

	# Advance past all lifetimes and verify clean return + 0 leaked followers.
	fx.now += 2.0
	fx.step(DT)
	var followers_after: Array = fx.dstate.get("combat_attached_followers", [])
	_check(followers_after.is_empty() and not kin_mi.visible and not bool(kin_mi.get_meta("pic_live")) and pics.live == 0,
		"retired attached combat VFX returns to pool with 0 leaked followers")

	# 1b. Hiding anchor (simulating hide_live_hull setting _dmg_root.visible = false) immediately reclaims attached combat VFX.
	COMBAT_VFX.kinetic_impact(fx, target, hit_p, Vector3.LEFT, Vector3.LEFT, fx.now, 1.0, 1.2, "shell", Color.ORANGE, true)
	var hide_followers: Array = fx.dstate.get("combat_attached_followers", [])
	_check(hide_followers.size() == 1 and pics.live == 1,
		"attached combat VFX registers live follower before anchor hide (followers=%d, live=%d)" % [hide_followers.size(), pics.live])
	var hide_mi := hide_followers[0]["mi"] as MeshInstance3D if not hide_followers.is_empty() else null
	target._dmg_root.visible = false
	COMBAT_VFX.update_surface_followers(fx)
	_check(hide_mi != null and not hide_mi.visible and not bool(hide_mi.get_meta("pic_live"))
		and pics.live == 0 and (fx.dstate.get("combat_attached_followers", []) as Array).is_empty(),
		"hiding anchor immediately reclaims attached combat VFX follower card in update_surface_followers()")
	target._dmg_root.visible = true
	fx.now += 1.0
	fx.step(DT)
	_check(pics.live == 0, "expired timer after early hide-reclaim keeps pics.live at 0 (live=%d)" % pics.live)

	# 2. Attached CORE.hit_body reuses prewarmed core_body pool, stays under anchor while live, and returns to fx on retire.
	var made_c := pics.made
	var reused_c := pics.reused
	var core_p: Vector3 = target.root.global_position + Vector3(0.0, 1.5, 0.0)
	CORE.hit_body(fx, target, core_p, Vector3.UP, fx.now, 0.25, 110.0, false, 3.5, Color.ORANGE, false, 0.0,
		target.xf(), "tight", 0.0, Vector3.ZERO, "sunward", "", 0.0, target._dmg_root)
	var anchored_body := target._dmg_root.get_node_or_null("fx_staged_body") as MeshInstance3D
	_check(anchored_body != null and anchored_body.get_parent() == target._dmg_root
		and str(anchored_body.get_meta("pic_key")) == "core_body"
		and pics.made == made_c and pics.reused == reused_c + 1,
		"attached core burst stays child of anchor and reuses prewarmed core_body pool (made=%d, reused=%d)" % [
			pics.made - made_c, pics.reused - reused_c])

	fx.now += 0.50
	fx.step(DT)
	_check(anchored_body != null and is_instance_valid(anchored_body) and anchored_body.get_parent() == fx
		and not anchored_body.visible and not bool(anchored_body.get_meta("pic_live"))
		and pics.live == 0 and (fx.dstate.get("core_attached_pics", []) as Array).is_empty(),
		"retired attached core burst reparents cleanly back under fx, returns to pool, and prunes core_attached_pics")

	# 2b. Freeing an anchor (both free() and queue_free()) while core_body is active leaves pics.live == 0 and prunes core_attached_pics.
	var anc_free := Node3D.new()
	holder.add_child(anc_free)
	anc_free.global_position = core_p
	CORE.hit_body(fx, target, core_p, Vector3.UP, fx.now, 0.40, 110.0, false, 3.5, Color.ORANGE, false, 0.0,
		target.xf(), "tight", 0.0, Vector3.ZERO, "sunward", "", 0.0, anc_free)
	var body_free := anc_free.get_node_or_null("fx_staged_body") as MeshInstance3D
	_check(body_free != null and pics.live == 1 and (fx.dstate.get("core_attached_pics", []) as Array).size() == 1,
		"active attached core_body tracked before anchor.free() (live=%d)" % pics.live)
	anc_free.free()
	_check(pics.live == 0 and (fx.dstate.get("core_attached_pics", []) as Array).is_empty()
		and is_instance_valid(body_free) and body_free.get_parent() == fx and not body_free.visible
		and not bool(body_free.get_meta("pic_live")),
		"anchor.free() immediately reclaims active core_body to fx with pics.live == 0 and 0 stale core_attached_pics")
	fx.now += 0.60
	fx.step(DT)
	_check(pics.live == 0 and (fx.dstate.get("core_attached_pics", []) as Array).is_empty(),
		"post-expiry after anchor.free() keeps pics.live == 0 with 0 stale core_attached_pics")

	var anc_q := Node3D.new()
	holder.add_child(anc_q)
	anc_q.global_position = core_p
	CORE.hit_body(fx, target, core_p, Vector3.UP, fx.now, 0.40, 110.0, false, 3.5, Color.ORANGE, false, 0.0,
		target.xf(), "tight", 0.0, Vector3.ZERO, "sunward", "", 0.0, anc_q)
	var body_q := anc_q.get_node_or_null("fx_staged_body") as MeshInstance3D
	_check(body_q != null and pics.live == 1, "active attached core_body tracked before anchor.queue_free() (live=%d)" % pics.live)
	anc_q.queue_free()
	await process_frame
	_check(pics.live == 0 and (fx.dstate.get("core_attached_pics", []) as Array).is_empty()
		and is_instance_valid(body_q) and body_q.get_parent() == fx and not body_q.visible
		and not bool(body_q.get_meta("pic_live")),
		"anchor.queue_free() reclaims active core_body to fx with pics.live == 0 and 0 stale core_attached_pics")
	fx.now += 0.60
	fx.step(DT)
	_check(pics.live == 0 and (fx.dstate.get("core_attached_pics", []) as Array).is_empty(),
		"post-expiry after anchor.queue_free() keeps pics.live == 0 with 0 stale core_attached_pics")

	# 2c. Direct external free() on a tracked pooled picture still decrements pics.live cleanly via free_picture().
	var doomed := fx.picture("core_body", func() -> ShaderMaterial: return CORE._material(fx, "sunward_hit"), "fx_doomed_probe")
	var doomed_gen := int(doomed.get_meta("pic_gen", 0))
	fx.later(fx.now + 0.05, fx.free_picture.bind(weakref(doomed), doomed_gen))
	_check(pics.live == 1, "direct pooled picture increments pics.live before external free()")
	doomed.free()
	fx.now += 0.10
	fx.step(DT)
	_check(pics.live == 0, "external free() of a tracked pooled picture cleans pics.live back to 0 on expiry")

	# 3. Park encounter reclaims still-live attached core bursts before encounter ship nodes are freed.
	CORE.hit_body(fx, target, core_p, Vector3.UP, fx.now, 0.40, 110.0, false, 3.5, Color.ORANGE, false, 0.0,
		target.xf(), "tight", 0.0, Vector3.ZERO, "sunward", "", 0.0, target._dmg_root)
	var live_core := target._dmg_root.get_node_or_null("fx_staged_body") as MeshInstance3D
	fx.park_encounter()
	_check(live_core != null and is_instance_valid(live_core) and live_core.get_parent() == fx and not live_core.visible,
		"park_encounter reclaims live attached core bursts back under fx before ship teardown")

	fx.release(false)
	holder.free()
	fx.free()


func _test_pilot_scrap_cache_and_worker(world: Node3D, cam: Camera3D) -> void:
	HULL.pause_late_watch()
	PILOT.clear_static()
	_check(PILOT._scrap_meshes.is_empty(), "pilot scrap mesh cache starts empty after clear_static")

	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "high", "shake": 0.0, "seed": 4111, "director": false})
	var holder := Node3D.new()
	world.add_child(holder)

	# 1. Off-thread async completion parity for Sunward and Glasswright hulls.
	for row in [["sun_async", "sunward", PILOT.SUNWARD], ["gls_async", "glasswrights", PILOT.GLASS]]:
		var s = _add_ship(holder, fx, row[0], row[1], "Cruiser", Vector3(0.0, 0.0, 0.0))
		var key: String = row[2]
		var specs := PILOT._scrap_specs(key)
		var done := false
		var polls := 0
		var t_start := Time.get_ticks_msec()
		while not done and Time.get_ticks_msec() - t_start < 15000:
			done = PILOT.prepare_scrap_async(fx, s, key, Time.get_ticks_usec() + 4000)
			polls += 1
			if not done:
				await process_frame
		_check(done and fx._scrap_tasks.is_empty(),
			"%s off-thread scrap worker completes cleanly with 0 pending tasks (polls=%d)" % [row[1], polls])
		var prep: Dictionary = s.get_meta("pilot_scrap_paint") if s.has_meta("pilot_scrap_paint") else {}
		var rows: Dictionary = prep.get("rows", {})
		var first: Dictionary = prep.get("first", {})
		var first_mesh := first.get("mesh") as ArrayMesh
		var s0_arr: Array = first_mesh.surface_get_arrays(0) if first_mesh != null and first_mesh.get_surface_count() == 2 else []
		_check(rows.size() == specs.size() and first_mesh != null and first_mesh.get_surface_count() == 2
			and not s0_arr.is_empty() and s0_arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array
			and not (s0_arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).is_empty(),
			"%s async scrap produces complete 2-surface painted ArrayMeshes (%d/%d)" % [row[1], rows.size(), specs.size()])

	# Verify static scrap mesh cache populated and reuses exact Mesh instances across ships.
	var cached_count := PILOT._scrap_meshes.size()
	var sample_path := String(PILOT._scrap_specs(PILOT.SUNWARD)[0]["path"])
	var sample_mesh_before = PILOT._scrap_meshes[sample_path]["mesh"]
	var s_sync = _add_ship(holder, fx, "sun_sync", "sunward", "Cruiser", Vector3(25.0, 0.0, 0.0))
	var sync_ok := PILOT.prepare_scrap(fx, s_sync, PILOT.SUNWARD, Time.get_ticks_usec() + 5000000)
	_check(sync_ok and cached_count >= 12 and PILOT._scrap_meshes.size() == cached_count
		and PILOT._scrap_meshes[sample_path]["mesh"] == sample_mesh_before,
		"static scrap mesh cache reuses identical Mesh + surface arrays across deaths (cached=%d)" % cached_count)

	# 2. Mid-flight cancellation via cancel_scrap, park_encounter, and release(false).
	var s_c1 = _add_ship(holder, fx, "cancel_1", "glasswrights", "Cruiser", Vector3(-25.0, 0.0, 0.0))
	var s_c2 = _add_ship(holder, fx, "cancel_2", "sunward", "Cruiser", Vector3(-50.0, 0.0, 0.0))
	PILOT.prepare_scrap_async(fx, s_c1, PILOT.GLASS, Time.get_ticks_usec() + 4000)
	PILOT.prepare_scrap_async(fx, s_c2, PILOT.SUNWARD, Time.get_ticks_usec() + 4000)
	PILOT.cancel_scrap(fx, s_c1)
	fx.park_encounter()
	_check(fx._scrap_tasks.is_empty(), "park_encounter drains or retires all active scrap worker tasks")

	fx.reset_encounter()
	var s_c3 = _add_ship(holder, fx, "cancel_3", "glasswrights", "Cruiser", Vector3(50.0, 0.0, 0.0))
	PILOT.prepare_scrap_async(fx, s_c3, PILOT.GLASS, Time.get_ticks_usec() + 4000)
	fx.release(false)
	FX.drain_retired()
	_check(fx._scrap_tasks.is_empty() and FX.retired_count() == 0,
		"mid-flight scrap release + drain leaves 0 leaked worker tasks")

	holder.free()
	fx.free()
	STATIC_CACHES.clear_all()
	_check(PILOT._scrap_meshes.is_empty(), "StaticCaches.clear_all clears pilot static scrap mesh cache")


func _test_glasswright_scrap_split_race_and_unprepared(world: Node3D, cam: Camera3D) -> void:
	HULL.pause_late_watch()
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "high", "shake": 0.0, "seed": 4114, "director": false})
	var holder := Node3D.new()
	world.add_child(holder)
	var specs := PILOT._scrap_specs(PILOT.GLASS)

	# 1. Split arrives while async Glasswright scrap worker is still active on WorkerThreadPool:
	# _consume_scrap must join and finalize it instead of cancelling and dropping the hull's finish.
	for sp in specs:
		PILOT._baked_scrap(String(sp["path"]))
	var glass_mat := _make_textured_mat(Color(0.14, 0.58, 0.78))
	var s_race = _add_ship(holder, fx, "gls_race", "glasswrights", "Cruiser", Vector3.ZERO, glass_mat)
	var dis := PILOT.prepare_scrap_async(fx, s_race, PILOT.GLASS, Time.get_ticks_usec() + 5000000)
	var prep_race: Dictionary = s_race.get_meta("pilot_scrap_paint") if s_race.has_meta("pilot_scrap_paint") else {}
	_check(not dis and prep_race.has("worker_tid"),
		"Glasswright async scrap dispatches active WorkerThreadPool task before split")
	var notes_before := fx.notes.size()
	var race_ok := PILOT.glass_scrap(fx, s_race, s_race.xf(), s_race.to_world(Vector3(0.0, 1.75, 0.0)), Vector3.UP, Vector3.ZERO)
	var race_cast := fx.find_child("pilot_glasswright_scrap", true, false) as PILOT.Fracture
	var race_panes := 0
	var race_ribs := 0
	var race_own_finish := true
	if race_cast != null:
		for row: Dictionary in race_cast.rows:
			var node: Node3D = row["node"]
			var path: String = str(node.get_meta("pilot_piece", ""))
			if node.has_meta("pilot_piece_fallback"):
				race_own_finish = false
			if path in PILOT.GLASS_RIBS:
				race_ribs += 1
			else:
				race_panes += 1
				var src_mat := node.get_meta("pilot_paint_source", null) as Material
				if src_mat == null:
					race_own_finish = false
	var race_warned := false
	for idx in range(notes_before, fx.notes.size()):
		if String(fx.notes[idx]).contains("gls_race"):
			race_warned = true
	_check(race_ok and race_cast != null and is_equal_approx(race_cast.born, fx.now)
		and race_panes == 18 and race_ribs == 3 and race_own_finish and not race_warned
		and fx._scrap_tasks.is_empty() and not s_race.has_meta("pilot_scrap_paint"),
		"split-before-worker-finishes preserves all 18 panes and 3 ribs in hull finish (panes=%d, ribs=%d, tasks=%d)" % [
			race_panes, race_ribs, fx._scrap_tasks.size()])
	if race_cast != null and is_instance_valid(race_cast.get_parent()):
		race_cast.get_parent().free()

	# 2. Tight manual-clock Glasswright death reaches breakup with full painted scrap at wreck.t0.
	var s_full = _add_ship(holder, fx, "gls_full", "glasswrights", "Cruiser", Vector3(30.0, 0.0, 0.0), glass_mat)
	DEATH.precompute(fx, s_full)
	if s_full.has_meta("cut_task"):
		fx.join_death_cut(s_full.get_meta("cut_task"), Time.get_ticks_msec() + 5000)
	DEATH.finish_precompute(fx, s_full)
	fx.finish_death_pieces_now(s_full, s_full.get_meta("cut_job", {}))
	var full_live: MeshInstance3D = s_full.meshes[0]
	fx.death(s_full.id, "big", {"contact": Vector3(3.0, 1.75, 0.0)})
	for i in 180:
		fx.step(DT)
		if not full_live.visible:
			break
	var full_cast := fx.find_child("pilot_glasswright_scrap", true, false) as PILOT.Fracture
	var full_wrecks: Array = fx.dstate.get("wrecks", [])
	var full_t0: float = float(full_wrecks.back()["t0"]) if not full_wrecks.is_empty() else -1.0
	_check(not full_live.visible and full_cast != null and is_equal_approx(full_cast.born, full_t0)
		and full_cast.rows.size() == specs.size() and fx._scrap_tasks.is_empty(),
		"manual-clock Glasswright death begins painted scrap at split before core (rows=%d/%d)" % [
			full_cast.rows.size() if full_cast != null else 0, specs.size()])

	# 3. Unprepared Glasswright breakup (issue 3064): prep finishes before split, then stripping
	# pilot_scrap_paint and bvh_ranges still throws a rigid plate wearing the hull's own finish.
	var fx_unprep := FX.new()
	world.add_child(fx_unprep)
	fx_unprep.manual = true
	fx_unprep.setup({"camera": cam, "quality": "high", "shake": 0.0, "seed": 4115, "director": false})
	var s_unprep = _add_ship(holder, fx_unprep, "gls_unprep", "glasswrights", "Cruiser", Vector3(-30.0, 0.0, 0.0), glass_mat)
	DEATH.precompute(fx_unprep, s_unprep)
	if s_unprep.has_meta("cut_task"):
		fx_unprep.join_death_cut(s_unprep.get_meta("cut_task"), Time.get_ticks_msec() + 5000)
	DEATH.finish_precompute(fx_unprep, s_unprep)
	fx_unprep.finish_death_pieces_now(s_unprep, s_unprep.get_meta("cut_job", {}))
	var unprep_live: MeshInstance3D = s_unprep.meshes[0]
	fx_unprep.death(s_unprep.id, "big", {"contact": Vector3(3.0, 1.75, 0.0)})
	var dropped_scrap := false
	for i in 180:
		if not dropped_scrap and s_unprep.has_meta("pilot_scrap_paint"):
			var p: Dictionary = s_unprep.get_meta("pilot_scrap_paint")
			if (p["rows"] as Dictionary).size() == specs.size():
				s_unprep.remove_meta("pilot_scrap_paint")
				s_unprep.hull.bvh_ranges = []
				dropped_scrap = true
		fx_unprep.step(DT)
		if not unprep_live.visible:
			break
	var unprep_hull_plate := false
	for b in fx_unprep.dstate.get("debris", []):
		var mi := b.get_node_or_null("mesh") as MeshInstance3D
		if mi != null and str(mi.get_meta("debris_finish", "")).begins_with("hull_"):
			unprep_hull_plate = true
			break
	_check(dropped_scrap and not unprep_live.visible and unprep_hull_plate and fx_unprep._scrap_tasks.is_empty(),
		"unprepared Glasswright breakup throws a rigid plate in the hull's own finish (issue 3064)")

	fx_unprep.release(false)
	fx_unprep.free()
	fx.release(false)
	holder.free()
	fx.free()
	STATIC_CACHES.clear_all()


func _test_scrap_worker_deadlock_resistance(world: Node3D, cam: Camera3D) -> void:
	HULL.pause_late_watch()
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "high", "shake": 0.0, "seed": 4117, "director": false})
	var holder := Node3D.new()
	world.add_child(holder)

	var glass_specs := PILOT._scrap_specs(PILOT.GLASS)
	var sun_specs := PILOT._scrap_specs(PILOT.SUNWARD)
	for sp in glass_specs:
		PILOT._baked_scrap(String(sp["path"]))
	for sp in sun_specs:
		PILOT._baked_scrap(String(sp["path"]))

	var glass_mat := _make_textured_mat(Color(0.16, 0.54, 0.76))
	var s_prep = _add_ship(holder, fx, "sat_prep", "glasswrights", "Cruiser", Vector3.ZERO, glass_mat)
	var s_cons = _add_ship(holder, fx, "sat_cons", "sunward", "Cruiser", Vector3(30.0, 0.0, 0.0))

	# (a) Saturating low-priority WorkerThreadPool slots must NOT block high-priority scrap prepare or consume.
	var blocker_count := maxi(2, OS.get_processor_count())
	var lp_gate := Semaphore.new()
	var lp_tids: Array[int] = []
	for _i in blocker_count:
		lp_tids.append(WorkerThreadPool.add_task(func() -> void: lp_gate.wait(), false))
	OS.delay_msec(10)

	var dis_sat := PILOT.prepare_scrap_async(fx, s_prep, PILOT.GLASS, Time.get_ticks_usec() + 5000000, true)
	var had_prep_tid := s_prep.has_meta("pilot_scrap_paint") and (s_prep.get_meta("pilot_scrap_paint") as Dictionary).has("worker_tid")
	var t_prep0 := Time.get_ticks_msec()
	var done_sat := false
	for _attempt in 4:
		done_sat = PILOT.prepare_scrap_async(fx, s_prep, PILOT.GLASS, Time.get_ticks_usec() + 5000000, true)
		if done_sat:
			break
	var prep_ms := Time.get_ticks_msec() - t_prep0
	var prep_sat_after: Dictionary = s_prep.get_meta("pilot_scrap_paint") if s_prep.has_meta("pilot_scrap_paint") else {}
	var prep_rows: Dictionary = prep_sat_after.get("rows", {})
	_check(not dis_sat and had_prep_tid and done_sat
		and prep_rows.size() == glass_specs.size() and fx._scrap_tasks.is_empty() and prep_ms < 2000,
		"low-priority saturation (%d blockers) does not block high-priority prepare_scrap_async(..., join_worker=true) (rows=%d/%d, ms=%d)" % [
			blocker_count, prep_rows.size(), glass_specs.size(), prep_ms])

	var dis_cons := PILOT.prepare_scrap_async(fx, s_cons, PILOT.SUNWARD, Time.get_ticks_usec() + 5000000, false)
	var had_cons_tid := s_cons.has_meta("pilot_scrap_paint") and (s_cons.get_meta("pilot_scrap_paint") as Dictionary).has("worker_tid")
	var t_cons0 := Time.get_ticks_msec()
	var consumed := PILOT._consume_scrap(fx, s_cons, sun_specs, PILOT.SUNWARD)
	var cons_ms := Time.get_ticks_msec() - t_cons0
	var cons_rows: Dictionary = consumed.get("rows", {})
	var cons_first: Dictionary = consumed.get("first", {})
	_check(not dis_cons and had_cons_tid
		and cons_rows.size() == sun_specs.size() and not cons_first.is_empty()
		and fx._scrap_tasks.is_empty() and not s_cons.has_meta("pilot_scrap_paint") and cons_ms < 2000,
		"low-priority saturation (%d blockers) does not block high-priority _consume_scrap() (rows=%d/%d, ms=%d)" % [
			blocker_count, cons_rows.size(), sun_specs.size(), cons_ms])

	for _i in lp_tids.size():
		lp_gate.post()
	for btid in lp_tids:
		WorkerThreadPool.wait_for_task_completion(btid)

	# (b) Even an artificially blocked scrap task returns false boundedly from join_scrap_task / prepare_scrap_async
	# and is cancelled and retired cleanly by _consume_scrap without deadlocking.
	var s_stuck = _add_ship(holder, fx, "stuck_scrap", "glasswrights", "Cruiser", Vector3(-30.0, 0.0, 0.0), glass_mat)
	var stuck_gate := Semaphore.new()
	var stuck_work := PILOT.ScrapWork.new()
	var stuck_tid := WorkerThreadPool.add_task(func() -> void: stuck_gate.wait(), false)
	fx.register_scrap_task(stuck_tid, stuck_work)
	s_stuck.set_meta("pilot_scrap_paint", {
		"rows": {},
		"first": {},
		"worker": stuck_work,
		"worker_tid": stuck_tid,
		"worker_idx": 0,
	})

	var t_bound0 := Time.get_ticks_msec()
	var joined_stuck := fx.join_scrap_task(stuck_tid, Time.get_ticks_msec() + 50)
	var bound_ms := Time.get_ticks_msec() - t_bound0
	_check(not joined_stuck and bound_ms >= 40 and bound_ms < 1000 and fx._scrap_tasks.has(stuck_tid),
		"join_scrap_task returns false boundedly on blocked scrap task and keeps tid tracked (ms=%d)" % bound_ms)

	var t_async_stuck0 := Time.get_ticks_msec()
	var async_stuck_done := PILOT.prepare_scrap_async(fx, s_stuck, PILOT.GLASS, Time.get_ticks_usec() + 5000000, true)
	var async_stuck_ms := Time.get_ticks_msec() - t_async_stuck0
	_check(not async_stuck_done and async_stuck_ms >= 450 and async_stuck_ms < 2500 and fx._scrap_tasks.has(stuck_tid),
		"prepare_scrap_async(..., join_worker=true) returns false boundedly when scrap worker is blocked (ms=%d)" % async_stuck_ms)

	var t_ret0 := Time.get_ticks_msec()
	var stuck_prep := PILOT._consume_scrap(fx, s_stuck, glass_specs, PILOT.GLASS)
	var ret_ms := Time.get_ticks_msec() - t_ret0
	_check(ret_ms >= 450 and ret_ms < 2500
		and stuck_prep.has("rows") and stuck_prep.has("first")
		and (stuck_prep["rows"] as Dictionary).is_empty() and (stuck_prep["first"] as Dictionary).is_empty()
		and stuck_work.cancelled and not fx._scrap_tasks.has(stuck_tid)
		and not s_stuck.has_meta("pilot_scrap_paint") and FX.retired_count() >= 1,
		"_consume_scrap retires blocked scrap task boundedly without hanging and returns valid fallback dict (ms=%d, retired=%d)" % [
			ret_ms, FX.retired_count()])

	stuck_gate.post()
	FX.drain_retired()
	_check(FX.retired_count() == 0,
		"releasing blocked scrap semaphore drains retired task cleanly (retired=%d)" % FX.retired_count())

	fx.release(false)
	holder.free()
	fx.free()
	STATIC_CACHES.clear_all()


func _test_power_down_caching_parity(world: Node3D, cam: Camera3D) -> void:
	HULL.pause_late_watch()
	HULL.reset_late()
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "low", "shake": 0.0, "seed": 4112, "director": false})
	fx.warmup_batch = 0

	var holder := Node3D.new()
	world.add_child(holder)
	var shared_mat := _make_textured_mat(Color(0.6, 0.65, 0.72))
	# 3 meshes: meshes[0] and meshes[1] share (shared_mat, IDENTITY pose); meshes[2] has shifted pose.
	var s = _add_ship(holder, fx, "pw_ship", "sunward", "Cruiser", Vector3.ZERO, shared_mat, 3)
	await fx.warmup(cam, 0)
	_check(HULL.late_shader_count() == 0, "power_down warmup ends with 0 late shaders")

	# Also create a private per-ship damage surface on meshes[2] to verify in-place shader switch without duplicate().
	var mi0 := s.meshes[0] as MeshInstance3D
	var mi1 := s.meshes[1] as MeshInstance3D
	var mi2 := s.meshes[2] as MeshInstance3D
	var priv_dmg: ShaderMaterial = s.damage_surface(fx, mi2, 0, shared_mat)
	mi2.set_surface_override_material(0, priv_dmg)

	s.dead = true
	s.death_tier = "cruiser"
	s.death_big = true
	DEATH._power_down(fx, s)
	DEATH._power_down_step(fx, s, -1)

	var p0 := mi0.get_surface_override_material(0) as ShaderMaterial
	var p1 := mi1.get_surface_override_material(0) as ShaderMaterial
	var p2 := mi2.get_surface_override_material(0) as ShaderMaterial
	var mats: Array = s.get_meta("death_power") if s.has_meta("death_power") else []

	_check(p0 != null and p1 != null and p0 == p1,
		"power_down reuses exact cached ShaderMaterial across surfaces sharing (source, pose)")
	_check(p2 != null and p2 == priv_dmg and p2 != p0,
		"power_down switches private per-ship damage ShaderMaterial in place without duplicate()")
	_check(mats.size() == 2 and mats.has(p0) and mats.has(p2),
		"death_power list is deduplicated to unique ShaderMaterials (%d)" % mats.size())
	_check(not s.has_meta("death_power_queue") and not s.has_meta("death_power_cache") and not s.has_meta("death_power_seen"),
		"power_down cleans up queue, cache, and seen metas when complete")
	var steps0: Variant = p0.get_shader_parameter("death_steps")
	var steps2: Variant = p2.get_shader_parameter("death_steps")
	_check(steps0 is Vector3 and (steps0 as Vector3).is_equal_approx(Vector3(4.0, 0.06, 0.12))
		and steps2 is Vector3 and (steps2 as Vector3).is_equal_approx(Vector3(4.0, 0.06, 0.12)),
		"cached and in-place power_down materials keep exact cruiser lights-out bands")
	_check(HULL.late_shader_count() == 0,
		"power_down caching path produces 0 late shaders (late=%d)" % HULL.late_shader_count())

	fx.release(false)
	holder.free()
	fx.free()


func _test_encounter_state_leak_closure(world: Node3D, cam: Camera3D) -> void:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "low", "shake": 0.0, "seed": 4113, "director": false})

	var required_keys := [
		"beam_poses",
		"death_pieces",
		"death_links",
		"shield_surface_followers",
		"combat_attached_followers",
		"core_attached_pics",
		"lw_attached",
		"shield_refract",
		"pen_stop_at",
	]
	for k in required_keys:
		_check(FX.ENCOUNTER_STATE.has(k), "ENCOUNTER_STATE lists " + k)
		fx.dstate[k] = [{"sentinel": k}] if k != "pen_stop_at" else 12.5

	fx.park_encounter()
	var leaked: Array[String] = []
	for k in required_keys:
		if fx.dstate.has(k):
			var v: Variant = fx.dstate[k]
			var empty: bool = (v is Array and (v as Array).is_empty()) or (v is Dictionary and (v as Dictionary).is_empty())
			if not empty:
				leaked.append(k)
	_check(leaked.is_empty(),
		"park_encounter clears all tracked ENCOUNTER_STATE keys with 0 leaks (leaked=%s)" % str(leaked))

	fx.release(false)
	fx.free()


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 95.0, 120.0), Vector3.ZERO)
	cam.current = true

	await _test_batching_burst_and_prewarm(world, cam)
	await _test_pooled_attached_vfx_and_core(world, cam)
	await _test_pilot_scrap_cache_and_worker(world, cam)
	_test_glasswright_scrap_split_race_and_unprepared(world, cam)
	_test_scrap_worker_deadlock_resistance(world, cam)
	await _test_power_down_caching_parity(world, cam)
	_test_encounter_state_leak_closure(world, cam)

	world.queue_free()
	await process_frame
	STATIC_CACHES.clear_all()
	_check(sink.errors.is_empty(),
		"0 engine/script ERROR lines during headless execution (got %d: %s)" % [sink.errors.size(), str(sink.errors.slice(0, 3))])
	print("COMBAT_VFX_BATCH_PERF %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(1 if failures > 0 else 0)
