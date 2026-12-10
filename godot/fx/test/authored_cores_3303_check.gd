extends SceneTree
# Issue 3303 run 1 (RULEBOOK 6.9a, R492): verify that with VS_LAYER_SPLIT unset AND =all,
# no CORE_BODY procedural billboard and no untextured SPRITE kind 0 or kind 24 pop draws on
# any hit or death (Meridian, Hullbreaker, Eclipse, Glasswright, Sunward, wing death, station fall).

const FX := preload("res://fx/fx.gd")
const CORE := preload("res://fx/layers/core.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")

var failures := 0


func _init() -> void:
	GUARD.arm(self, "authored_cores_3303_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + msg)
	if not ok:
		failures += 1
		push_error(msg)


func _ship(world: Node3D, fx: FX, id: String, faction: String, cls := "Cruiser", at := Vector3.ZERO):
	var holder := Node3D.new()
	holder.position = at
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(3.0, 1.0, 2.0) if cls == "Squadron" else Vector3(20.0, 4.0, 6.0)
	box.subdivide_width = 5 if cls == "Squadron" else 11
	box.subdivide_height = 2
	box.subdivide_depth = 3
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	fx.add_ship(id, holder, {"faction": faction, "cls": cls, "size": 1.0, "squadron": cls == "Squadron", "meshes": [mi]})
	return fx.ship(id)


func _verify_core_node(mi: MeshInstance3D, label: String, expected_substr := "") -> void:
	_check(mi != null, label + ": core node spawned")
	if mi == null: return
	var mat := mi.material_override as ShaderMaterial
	_check(mat != null and CORE.is_core_mat(mat), label + ": uses authored CORE_FLIPBOOK shader")
	if mat == null: return
	var atlas := mat.get_shader_parameter("atlas") as Texture2D
	var motion := mat.get_shader_parameter("motion") as Texture2D
	var thick := mat.get_shader_parameter("thickness") as Texture2D
	_check(atlas != null and motion != null and thick != null,
		label + ": binds authored atlas, motion and thickness textures")
	if atlas != null:
		var path := atlas.resource_path
		_check(path.begins_with("res://fx/atlases/") and path.ends_with(".png"),
			label + ": atlas is authored PNG (" + path + ")")
		if not expected_substr.is_empty():
			_check(path.contains(expected_substr),
				"%s: atlas path %s contains %s" % [label, path, expected_substr])


func _advance(fx: FX, seconds: float) -> void:
	var target: float = fx.now + seconds
	while fx.now < target:
		fx.step(1.0 / 30.0)
		await process_frame


func _live_core(fx: FX) -> MeshInstance3D:
	var best: MeshInstance3D = null
	var best_born := -INF
	for child in fx.get_children():
		if not (child is MeshInstance3D): continue
		if str(child.get_meta("fx_picture_kind", "")) != "core": continue
		if not child.get_meta("pic_live", false): continue
		var m := child.material_override as ShaderMaterial
		var b := float(m.get_shader_parameter("born")) if m != null else 0.0
		if b >= best_born:
			best_born = b
			best = child
	return best


func _live_pop(fx: FX) -> MeshInstance3D:
	for child in fx.get_children():
		if child is MeshInstance3D and str(child.get_meta("pic_key", "")) == "wgas|lw_muzzle_pop":
			return child
	return null


func _run_mode(split_val: String) -> void:
	var tag := "split=" + ("unset" if split_val.is_empty() else split_val)
	OS.set_environment("VS_LAYER_SPLIT", split_val)
	LAYERS.reset()
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 120, 120)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	fx.spr_kinds = {}

	# 1. Staged hits and contact pops across factions (hull + shield + crit).
	var att = _ship(world, fx, "att", "voidsworn", "Cruiser", Vector3(-60, 0, 0))
	var expected_hit := {
		"voidsworn": "lw_core_sunward_heavy_hit",
		"hegemony": "lw_core_sunward_heavy_hit",
		"corsair": "core_hullbreaker",
		"deathless": "core_eclipse",
		"ithar": "lw_core_glasswright_death",
	}
	for fac in expected_hit:
		var tgt = _ship(world, fx, "hit_" + fac, fac, "Cruiser", Vector3(0, 0, 0))
		WEAP._impact_at(fx, "macro", 3, tgt, {"p": Vector3.ZERO, "n": Vector3.UP, "gk": 1.0, "tk": 1.0},
			fx.now, tgt.fac.damage_glow, Vector3.DOWN, {"hull": 25.0, "crit": true}, 1.0, 0.0, false, LAYERS.mod("impact"))
		WEAP._impact_at(fx, "torp", 3, tgt, {"p": Vector3(0, 1, 0), "n": Vector3.UP, "local": Vector3(0, 1, 0), "shield": true, "gk": 1.0, "tk": 1.0},
			fx.now, tgt.fac.damage_glow, Vector3.DOWN, {"shield": 25.0, "hull": 0.0}, 1.0, 0.0, false, LAYERS.mod("impact"))
		fx.step(0.03)
		await process_frame
		if fac != "ithar":
			_verify_core_node(_live_core(fx), "%s hit %s" % [tag, fac], expected_hit[fac])
		else:
			CORE.hit_body(fx, tgt, Vector3.ZERO, Vector3.UP, fx.now, 0.4, 80.0, false, 3.8, tgt.fac.damage_glow, false)
			_verify_core_node(_live_core(fx), "%s hit_body %s" % [tag, fac], expected_hit[fac])
		var pop := _live_pop(fx)
		_check(pop != null, "%s %s contact pop uses authored lw_muzzle_pop" % [tag, fac])
		await _advance(fx, 0.9)

	# 2. Death cores across factions, wing death, and station fall.
	var death_cases := [
		["corsair", "cruiser", "core_hullbreaker"],
		["deathless", "cruiser", "core_eclipse"],
		["ithar", "cruiser", "lw_core_glasswright_death"],
		["voidsworn", "wing", "core_wing"],
	]
	# Issue 3139 run 5 + 3376 run 3: a real Meridian ship's death body routes through MERIDIAN.pop() (baked
	# lw_pop_meridian_death, zero shared CORE_FLIPBOOK card or soot mantle), tested separately from the generic
	# shipless hegemony fallback (death/cruiser/cool with shock-ring cells skipped).
	var heg = _ship(world, fx, "die_hegemony_cruiser", "hegemony", "Cruiser")
	var heg_core := CORE.death_body(fx, heg, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", false, heg.xf(), 1.0, 0.40)
	var heg_soot := CORE.soot_mantle(fx, heg, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", false, heg.xf(), 1.0, 0.40)
	var pops := 0
	for child in fx.get_children():
		if child is MeshInstance3D and child.get_meta("pic_live", true) and str(child.get_meta("pilot_kind", "")) == "lw_pop_meridian_death":
			pops += 1
	_check(heg_core == null and heg_soot == null and pops >= 1,
		"%s death hegemony/cruiser (real ship): draws baked Meridian pop card (%d) with no generic core or soot card" % [tag, pops])
	await _advance(fx, 0.8)
	CORE.death_body(fx, null, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", false, null, 1.0, 0.40, "hegemony")
	var heg_fb := _live_core(fx)
	_verify_core_node(heg_fb, "%s death hegemony/cruiser (shipless generic fallback)" % tag, "death/cruiser/cool")
	if heg_fb != null:
		var hm := heg_fb.material_override as ShaderMaterial
		var fr: Vector2 = hm.get_shader_parameter("frame_range")
		_check(fr.x >= 5.0, "%s Meridian generic fallback skips shock-ring cells 0..4 (start %.1f)" % [tag, fr.x])
	await _advance(fx, 0.8)
	for row in death_cases:
		var fac: String = row[0]
		var tier: String = row[1]
		var want: String = row[2]
		var cls := "Squadron" if tier == "wing" else "Cruiser"
		var s = _ship(world, fx, "die_%s_%s" % [fac, tier], fac, cls)
		CORE.death_body(fx, s, Vector3.ZERO, Vector3.UP, fx.now, tier, false, s.xf(), 1.0, 0.40)
		var card := _live_core(fx)
		_verify_core_node(card, "%s death %s/%s" % [tag, fac, tier], want)
		await _advance(fx, 0.8)

	# 2b. Glasswright full death (DEATH_LIFE) draws cropped active-cell glass_core through PILOT.GLASS.
	var glass_s = _ship(world, fx, "die_ithar_full", "ithar", "Cruiser")
	CORE.death_body(fx, glass_s, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", false, glass_s.xf(), 1.0, CORE.DEATH_LIFE)
	var gcard := _live_core(fx)
	_check(gcard != null, "%s Glasswright full death spawns authored stored-light core" % tag)
	if gcard != null:
		var gm := gcard.material_override as ShaderMaterial
		_check(gm != null and bool(gm.get_shader_parameter("glass_core"))
			and is_equal_approx(float(gm.get_shader_parameter("impact_cell_end")), 4.0)
			and (gm.get_shader_parameter("atlas_rect") as Vector4).z < 0.5,
			"%s Glasswright full death crops lw_core_glasswright_death to active cells 1..4" % tag)
	await _advance(fx, 0.8)

	# 3. Station fall uses authored core_station flipbook in warm FLAME mode for Corsair, Eclipse and Glasswright,
	#    while a non-station shipless capital blast keeps its faction core.
	var non_station_caps := {
		"corsair": "core_hullbreaker",
		"deathless": "core_eclipse",
		"ithar": "lw_core_glasswright_death",
		"hegemony": "death/capital/cool",
	}
	for fac in non_station_caps:
		CORE.death_body(fx, null, Vector3.ZERO, Vector3.UP, fx.now, "capital", false, null, 1.0, 0.40, fac)
		var cap_card := _live_core(fx)
		_verify_core_node(cap_card, "%s shipless non-station capital %s" % [tag, fac], non_station_caps[fac])
		_check(cap_card != null and str(cap_card.get_meta("core_atlas_kind", "")) != "core_station",
			"%s shipless non-station capital %s does not pick core_station" % [tag, fac])
		await _advance(fx, 0.8)

	for st_fac in ["corsair", "deathless", "ithar"]:
		var station := MeshInstance3D.new()
		var sbox := BoxMesh.new()
		sbox.size = Vector3(30, 12, 30)
		var sgeo := ArrayMesh.new()
		sgeo.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sbox.get_mesh_arrays())
		sgeo.surface_set_material(0, StandardMaterial3D.new())
		station.mesh = sgeo
		world.add_child(station)
		fx.station_fall(station, st_fac)
		fx.step(0.05)
		await process_frame
		var st_card := _live_core(fx)
		_verify_core_node(st_card, "%s station_fall %s" % [tag, st_fac], "core_station")
		var st_mat := st_card.material_override as ShaderMaterial if st_card != null else null
		_check(st_card != null and str(st_card.get_meta("core_atlas_kind", "")) == "core_station"
			and st_mat != null and is_equal_approx(float(st_mat.get_shader_parameter("mode")), CORE.FLAME),
			"%s station_fall %s forces FLAME mode and selects core_station over faction/glass style" % [tag, st_fac])
		await _advance(fx, 1.2)
		station.queue_free()
		await process_frame

	# 4. Zero untextured SPRITE kind 0 or kind 24 emitted on any hit or death.
	var k0 := int(fx.spr_kinds.get(0, 0))
	var k24 := int(fx.spr_kinds.get(24, 0))
	_check(k0 == 0 and k24 == 0,
		"%s zero untextured SPRITE kind 0 (%d) and kind 24 (%d) on hits and deaths" % [tag, k0, k24])

	# 5. Issue 3376: verify authored flash, arc, cable, implode, seam_tex, soot-free core cards, and separate soot mantle layer.
	for new_kind in ["death_arc", "death_cable", "death_implode", "flash_burst", "flash_prism"]:
		var tex := load(CORE._tex_path(new_kind, "color")) as Texture2D
		_check(tex != null, "%s authored 3376 flipbook exists: %s" % [tag, new_kind])
	var seam_tex := load("res://fx/atlases/cores/death_seam_crack.png") as Texture2D
	_check(seam_tex != null, "%s authored 3376 seam crack texture exists" % tag)
	var hb_s = _ship(world, fx, "soot_hb", "corsair", "Cruiser")
	CORE.hit_body(fx, hb_s, Vector3.ZERO, Vector3.UP, fx.now, 0.40, 80.0, false, 3.8, hb_s.fac.damage_glow, false)
	var hb_hit := _live_core(fx)
	var hb_hit_soot := float((hb_hit.material_override as ShaderMaterial).get_shader_parameter("soot")) if hb_hit != null else -1.0
	_check(hb_hit_soot == 0.0, "%s Hullbreaker live hit core keeps soot 0.0 (%.2f)" % [tag, hb_hit_soot])
	CORE.death_body(fx, hb_s, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", false, hb_s.xf(), 1.0, 0.50)
	var hb_card := _live_core(fx)
	var hb_soot := float((hb_card.material_override as ShaderMaterial).get_shader_parameter("soot")) if hb_card != null else -1.0
	_check(hb_soot == 0.0, "%s Hullbreaker death core keeps soot 0.0 (%.2f)" % [tag, hb_soot])
	var hb_mantle := CORE.soot_mantle(fx, hb_s, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", false, hb_s.xf(), 1.0, 0.50)
	_check(hb_mantle != null and str(hb_mantle.get_meta("fx_picture_kind", "")) == "soot" and not hb_mantle.has_meta("death_core_tier"),
		"%s Hullbreaker dark soot mantle draws on its own separate soot card" % tag)
	if hb_mantle != null:
		var mm := hb_mantle.material_override as ShaderMaterial
		_check(mm != null and mm.render_priority == 0 and bool(mm.get_shader_parameter("is_soot_card"))
			and float(mm.get_shader_parameter("soot")) > 0.5
			and is_equal_approx(float(mm.get_shader_parameter("flip_life")), 0.50),
			"%s Hullbreaker soot mantle renders behind core with flip_life locked to core duration (soot=%.2f, flip_life=%.2f)"
			% [tag, float(mm.get_shader_parameter("soot")) if mm != null else 0.0,
				float(mm.get_shader_parameter("flip_life")) if mm != null else -1.0])
	if hb_card != null:
		var cm_hb := hb_card.material_override as ShaderMaterial
		_check(is_equal_approx(float(cm_hb.get_shader_parameter("flip_life")), 0.0),
			"%s death core card keeps flip_life 0.0 (no pooled state leak)" % tag)
	# Real DEATH._core_flash call path spawns soot behind core and tracks both on the live separating break seam.
	var track_a := Node3D.new()
	var track_b := Node3D.new()
	world.add_child(track_a)
	world.add_child(track_b)
	track_a.position = Vector3(-1.0, 0.0, 0.0)
	track_b.position = Vector3(1.0, 0.0, 0.0)
	fx.dstate["break_tracks"] = []
	DEATH._core_flash(fx, Vector3.ZERO, 8.0, 70.0, Color.WHITE, null, Vector3.ZERO, hb_s, "cruiser",
		hb_s.xf(), track_a, Vector3.UP, Vector3.ZERO, Vector3.ZERO, track_b, Vector3.ZERO)
	var real_soot: MeshInstance3D = null
	var real_core: MeshInstance3D = null
	for child in fx.get_children():
		if not (child is MeshInstance3D) or not child.get_meta("pic_live", false): continue
		var pk := str(child.get_meta("fx_picture_kind", ""))
		if pk == "soot": real_soot = child
		elif pk == "core": real_core = child
	var tracked_soot := false
	for tr in fx.dstate.get("break_tracks", []):
		if (tr["pic"] as WeakRef).get_ref() == real_soot:
			tracked_soot = true
	_check(real_soot != null and real_core != null and tracked_soot
		and (real_soot.material_override as ShaderMaterial).render_priority < (real_core.material_override as ShaderMaterial).render_priority,
		"%s real DEATH._core_flash path spawns soot behind core and tracks it on the break seam" % tag)
	# Wide gap fallback on _step_break_tracks: once pieces drift wider than max_gap, tracked card anchors on torn lip track_a.
	track_a.position = Vector3(-12.0, 0.0, 0.0)
	track_b.position = Vector3(12.0, 0.0, 0.0)
	DEATH._step_break_tracks(fx)
	_check(real_soot != null and real_soot.global_position.distance_to(track_a.global_position) < 0.05,
		"%s _step_break_tracks anchors wide-gap tracked card on real torn lip instead of mid-air" % tag)
	# Eclipse _implode tail restores the 0.82 obsidian soot mantle alongside the collapse tail.
	var ec_s = _ship(world, fx, "soot_ec", "deathless", "Cruiser")
	ec_s.death_big = true
	ec_s.death_tier = "cruiser"
	track_a.position = Vector3(-0.2, 0.0, 0.0)
	track_b.position = Vector3(0.2, 0.0, 0.0)
	track_a.set_meta("piece_cen", Vector3.ZERO)
	ec_s.set_meta("death_break_anchor", [weakref(track_a), Vector3.ZERO, weakref(track_b), Vector3.ZERO])
	var ec_soot_before := 0
	for child in fx.get_children():
		if child is MeshInstance3D and child.get_meta("pic_live", false) and str(child.get_meta("fx_picture_kind", "")) == "soot":
			ec_soot_before += 1
	BEATS._implode(fx, ec_s, Vector3.ZERO, fx.now)
	var ec_soot_after := 0
	var ec_obs := 0.0
	for child in fx.get_children():
		if child is MeshInstance3D and child.get_meta("pic_live", false) and str(child.get_meta("fx_picture_kind", "")) == "soot":
			ec_soot_after += 1
			ec_obs = maxf(ec_obs, float((child.material_override as ShaderMaterial).get_shader_parameter("soot")))
	_check(ec_soot_after > ec_soot_before and ec_obs >= 0.80,
		"%s Eclipse _implode tail spawns separate 0.82 obsidian soot mantle (soot=%.2f)" % [tag, ec_obs])
	# Ryan Dec 9 cross-faction late-aftermath guards:
	# 1. MERIDIAN.active safely handles plain Object without two-arg Object.get() error.
	var plain_obj := Object.new()
	_check(not MERIDIAN.active(plain_obj), "%s MERIDIAN.active safely rejects plain Object via 1-arg get()" % tag)
	plain_obj.free()
	# 2. Meridian frigate _mini_pop uses anchored MERIDIAN.pop() with zero unanchored mid-air death_arc span cards.
	var heg_f = _ship(world, fx, "mini_heg", "hegemony", "Frigate")
	var mid_arcs_before := 0
	for child in fx.get_children():
		if child is MeshInstance3D and child.get_meta("pic_live", false) and str(child.get_meta("fx_picture_kind", "")) == "death_arc":
			mid_arcs_before += 1
	BEATS._mini_pop(fx, heg_f, Vector3.ZERO, fx.now)
	var mid_arcs_after := 0
	for child in fx.get_children():
		if child is MeshInstance3D and child.get_meta("pic_live", false) and str(child.get_meta("fx_picture_kind", "")) == "death_arc":
			mid_arcs_after += 1
	_check(mid_arcs_after == mid_arcs_before,
		"%s Meridian _mini_pop spawns zero unanchored mid-air death_arc cards" % tag)
	# 3. Hullbreaker _cables caps cross-gap stretch and snaps early at real bulkhead anchors when wide apart.
	var hb_w := {"nodes": [track_a, track_b], "fires": [], "tether_snapped": false}
	track_a.set_meta("arc_sites", PackedVector3Array([Vector3(0.0, 0.5, -1.0), Vector3(0.0, 0.5, 1.0)]))
	track_b.set_meta("arc_sites", PackedVector3Array([Vector3(0.0, 0.5, -1.0), Vector3(0.0, 0.5, 1.0)]))
	track_a.position = Vector3(-12.0, 0.0, 0.0)
	track_b.position = Vector3(12.0, 0.0, 0.0)
	var cables_before := 0
	for child in fx.get_children():
		if child is MeshInstance3D and child.get_meta("pic_live", false) and str(child.get_meta("fx_picture_kind", "")) == "death_cable":
			cables_before += 1
	BEATS._cables(fx, hb_s, hb_w, weakref(track_a), weakref(track_b), Color.WHITE, 0, false)
	var cables_after := 0
	for child in fx.get_children():
		if child is MeshInstance3D and child.get_meta("pic_live", false) and str(child.get_meta("fx_picture_kind", "")) == "death_cable":
			cables_after += 1
	_check(cables_after == cables_before and bool(hb_w.get("tether_snapped", false)),
		"%s Hullbreaker _cables snaps early on wide gap with zero stretched death_cable cards" % tag)
	var gl_s = _ship(world, fx, "soot_gl", "ithar", "Cruiser")
	_check(CORE.soot_mantle(fx, gl_s, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", false, gl_s.xf(), 1.0, 0.50) == null,
		"%s Glasswright death emits no soot mantle card" % tag)
	hb_s.set_meta("death_melt", true)
	_check(CORE.soot_mantle(fx, hb_s, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", false, hb_s.xf(), 1.0, 0.50) == null,
		"%s acid melt kill emits no soot mantle card" % tag)
	hb_s.remove_meta("death_melt")

	fx.release()
	world.queue_free()
	await process_frame


func _run() -> void:
	var core_script: Script = CORE
	_check(not core_script.get_script_constant_map().has("CORE_BODY"), "CORE_BODY procedural shader constant is retired")
	_check(not CORE.CORE_FLIPBOOK.contains("lum * 0.85") and not CORE.CORE_FLIPBOOK.contains("sqrt(baked_heat)"),
		"CORE_FLIPBOOK uses optical-depth/density-weighted heat without straight-alpha lum saturation or sqrt compression")
	var soot_branch_start := CORE.CORE_FLIPBOOK.find("} else if (is_soot_card) {")
	var soot_branch_end := CORE.CORE_FLIPBOOK.find("} else if (mode < 0.5) {", soot_branch_start)
	var soot_branch := CORE.CORE_FLIPBOOK.substr(soot_branch_start, soot_branch_end - soot_branch_start) if soot_branch_start >= 0 and soot_branch_end > soot_branch_start else ""
	_check(not soot_branch.is_empty() and not soot_branch.contains("deep_red"),
		"CORE_FLIPBOOK is_soot_card branch drops deep_red ember term so smoke keeps its own colour")
	var old := OS.get_environment("VS_LAYER_SPLIT")
	await _run_mode("")
	await _run_mode("all")
	OS.set_environment("VS_LAYER_SPLIT", old)
	LAYERS.reset()
	FX.clear_static()
	await process_frame
	print("AUTHORED_CORES_3303 " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures != 0 else 0)
