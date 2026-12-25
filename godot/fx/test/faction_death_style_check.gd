extends SceneTree

const PICS := preload("res://tools/ci/fx_pictures.gd")
const SHARED_CORE := preload("res://fx/layers/core.gd")
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 1399 (R367, Ryan's "Full faction deaths"): every faction dies in its own colours and break, from
# faction_looks.json "death". A box cruiser of each is killed with the strained death on (the game's default), at quality
# high with physics plates, against a plain control (corsair's look with its death entry removed: today's shared fire):
#   plain: its death pictures keep the baked colours (fac_fire off), it smokes, its torn faces glow orange;
#   ithar (shatter): white and rainbow fire, no smoke picture, solid shard light, stored-light faces.
#     The legacy cut has many chips. Layered debris keeps a few broad real panes instead.
#   deathless (peel): violet-white fire, plates peel off band by band before the split, the scene dims at its core flash
#     (and no other faction dims it, R389);
#   voidsworn (drumbeat, round 2): ember fire, a row of magazine pops down the broadside before the split;
#   hegemony (arc, round 2): blue-white fire, lightning ribbons jump the gap as the pieces part;
#     and again with its cut held 1.5 s past the split (a late cold cut): the arcs still strike (Artoo on 1399);
#   corsair (patch, round 2): red fire, patch plates tear loose before the split.
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BREAKUP := preload("res://fx/breakup_profile.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")
const SH := preload("res://fx/fx_shaders.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const LOOK := preload("res://fx/faction_look.gd")
const RENDER_LOOK := preload("res://render/look.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const LAYERS := preload("res://fx/fx_layers.gd")   # issue 2419: layer-split experiment switch (off by default)
var failures := 0


# Issue 2669 (R518): inspect every ring flushed through the rng pool so a DEATH_FRONT ring cannot slip past fx.step().
class SpyRingPool extends POOLS.Pool:
	var death_front := 0
	func flush() -> void:
		var rec: int = POOLS.STRIDE * vpp
		for r_i in n_pending:
			if int(round(pending[r_i * rec + 18])) == FX.RingKind.DEATH_FRONT:
				death_front += 1
		super.flush()


func _init() -> void:
	GUARD.arm(self, "faction_death_style_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + why)
	if not ok:
		failures += 1
		push_error(why)


func _run() -> void:
	var plain_look: Dictionary = (LOOK.of("hullbreakers") as Dictionary).duplicate()
	plain_look.erase("death")
	LOOK.table()["test_plain"] = plain_look
	_heat_curve()
	var today := await _kill("test_plain")
	var glass := await _kill("glasswrights")
	var ecl := await _kill("eclipse")
	var sun := await _kill("sunward")
	var heg := await _kill("meridian")
	var ash := await _kill("hullbreakers")
	var flesh := await _kill("chorus")
	# Artoo on 1399: a cold cut that finishes well after the nominal split (held 1.5 s here) must still get its arcs
	var heg_cold := await _kill("meridian", true)
	# A pilot fireball whose flash the budget refuses still draws, but stays calm.
	# Stage 2 caps the Sunward core at max_extent, so view close enough for its disc to cross flash_limit_px2().
	var busy := await _kill("sunward", false, true, "Cruiser", 40.0) if LAYERS.on("core") else {}
	LOOK.reload()
	if LAYERS.on("core"):
		var free_bright: bool = (sun["split_core_seen"] as Array).any(func(c): return c[0] > 1.0 and c[1] == 0.0)
		check(sun["core_refused"] == false and free_bright, "core layer: a booked Sunward core draws bright (%s)" % str(sun["split_core_seen"]))
		var calm: bool = not (busy["split_core_seen"] as Array).is_empty() and (busy["split_core_seen"] as Array).all(func(c): return c[0] <= 1.0 and c[1] == 1.0)
		check(busy["core_refused"] == true and calm, "core layer: a refused fireball draws calm (refused %s, %s)" % [str(busy["core_refused"]), str(busy["split_core_seen"])])
	# today's (no death entry)
	check(today["styled"] > 0, "plain: its core still inherits the hull damage hue")
	check(today["split_gas"] > 0, "plain: it uses the fallback vent amount")
	check(today["heat"] == "today", "plain: torn faces glow today's orange (%s)" % today["heat"])
	check(today.get("ember") == null or (today["ember"] as Vector3).is_equal_approx(Vector3(1.0, 0.36, 0.07)), "plain: its tear keeps today's ember (%s)" % str(today.get("ember")))
	# every styled faction
	for r in [glass, ecl, sun, heg, ash]:
		if r["fac"] == "sunward":
			check((r["core_seen"] as Array).size() > 0, "Sunward death reuses the weapon fireball")
		else:
			check(r["pics"] > 0 and r["styled"] == r["pics"], "%s: all %d death pictures take its own fire (%d styled)" % [r["fac"], r["pics"], r["styled"]])
		check(r["heat"] == "styled", "%s: torn faces glow its own colour (%s)" % [r["fac"], r["heat"]])
		if r["fac"] != "glasswrights":
			check(r.get("ember") is Vector3, "%s: its tear glows its own colour (%s)" % [r["fac"], str(r.get("ember"))])
	# Glasswrights
	check(glass["prism"], "ithar: stored light uses the faceted, non-flame mode")
	check(glass["smoke"] == 0, "ithar: no smoke picture (%d)" % glass["smoke"])
	check(int(glass["n_frag"]) == 3, "ithar: cruiser keeps three broad panes (%d)" % glass["n_frag"])
	# R518 (Ryan, Dec 2, issue 2669): no death of any size or faction draws the grey death front ring;
	# Cruiser and frigate metal deaths keep the core flash and light and vent at torn faces.
	check(not SH.RING.contains("RING_DEATH_FRONT"), "RING shader no longer carries the retired death front ring arm (R518)")
	for r in [today, glass, ecl, sun, heg, ash, flesh]:
		check(int(r["rings"]) == 0 and int(r["death_front_rings"]) == 0,
			"%s cruiser: no death front ring spawned (%d rings, %d DEATH_FRONT)" % [r["fac"], r["rings"], r["death_front_rings"]])
	for r in [sun, ash, heg, ecl, glass]:
		check(int(r["core_flash"]) == 1 and bool(r["core_light"]),
			"%s cruiser: keeps its own core flash (%d) and core light (%s)" % [r["fac"], r["core_flash"], str(r["core_light"])])
		# Issue 4579: Meridian warships break by electric arc discharge; DEATH.dsmoke gates split_gas to zero for them
		# even though LOOK.smoke("meridian") is still 0.25 for hits, breaches and strike-craft puffs.
		if LOOK.smoke(r["fac"]) > 0.0 and r["fac"] != "meridian":
			check(int(r["split_gas"]) >= 2 and bool(r["split_gas_layered"]),
				"%s cruiser: vents layered gas from torn faces (%d cards)" % [r["fac"], r["split_gas"]])
		else:
			check(int(r["split_gas"]) == 0, "%s cruiser: no smoke at the break" % r["fac"])
	var venting := [today, sun, ash]
	check(int(flesh["split_gas"]) == 0 and int(flesh["core_flash"]) == 0 and int(flesh["smoke"]) == 0,
		"chorus cruiser: rupture has no gas cards, fire core or smoke")
	for r in venting:
		check(r["split_gas_tail"] and float(r["split_gas_late_core"]) <= 0.001,
			"%s cruiser: the vent keeps its gas after the initial heat is gone" % r["fac"])
	for fac in ["sunward", "hullbreakers", "meridian", "eclipse", "glasswrights"]:
		var fr := await _kill(fac, false, false, "Frigate", 170.0)
		check(int(fr["rings"]) == 0 and int(fr["death_front_rings"]) == 0,
			"%s frigate (cam 170): no death front ring spawned (%d rings, %d DEATH_FRONT)" % [fac, fr["rings"], fr["death_front_rings"]])
		check(int(fr["core_flash"]) == 1 and bool(fr["core_light"]),
			"%s frigate: keeps its own core flash (%d) and core light (%s)" % [fac, fr["core_flash"], str(fr["core_light"])])
		check(int(fr["body_smoke"]) == 0,
			"%s frigate: no broad post-flash smoke body when pieces break (%d)" % [fac, fr["body_smoke"]])
		# Issue 4579: Meridian warships (every rules-unit hull, including frigates) ride the arc-discharge zero gate.
		if LOOK.smoke(fac) > 0.0 and fac != "meridian":
			check(int(fr["split_gas"]) >= 2 and bool(fr["split_gas_layered"]),
				"%s frigate: vents layered gas from torn faces (%d cards)" % [fac, fr["split_gas"]])
		else:
			check(int(fr["split_gas"]) == 0, "%s frigate: no smoke at the break" % fac)
	# Unforced frigate row (Codex / Board review on PR 2671): natural small-hull archetype selection without forcing ARCH_POP.
	var fr_nat := await _kill("sunward", false, false, "Frigate", 170.0, false, "fr_unforced_0")
	check(not bool(fr_nat["arch_forced"]) and int(fr_nat["arch"]) in [BEATS.ARCH_TORCH, BEATS.ARCH_SNAP, BEATS.ARCH_POP],
		"unforced frigate: uses natural breaking-core archetype (%d)" % int(fr_nat["arch"]))
	check(int(fr_nat["rings"]) == 0 and int(fr_nat["death_front_rings"]) == 0,
		"unforced frigate (cam 170): no death front ring spawned (%d rings, %d DEATH_FRONT)" % [fr_nat["rings"], fr_nat["death_front_rings"]])
	check(int(fr_nat["core_flash"]) == 1 and bool(fr_nat["core_light"]),
		"unforced frigate (arch %d): keeps its own core flash (%d) and core light (%s)" % [fr_nat["arch"], fr_nat["core_flash"], str(fr_nat["core_light"])])
	check(int(fr_nat["body_smoke"]) == 0 and int(fr_nat["split_gas"]) >= 2 and bool(fr_nat["split_gas_layered"]),
		"unforced frigate: vents layered gas (%d cards) with no broad body puff (%d)" % [fr_nat["split_gas"], fr_nat["body_smoke"]])
	# Issue 2455: shared FX vnoise sums lattice corners in ivec2 before hashing so the RTX 5080 compiler cannot
	# CSE-distribute (i + offset) * c into (i * c) + c and cut square tiles into shader noise
	var fx_common: String = SH.COMMON
	check(fx_common.contains("ivec2 ic = ivec2(i);") and not fx_common.contains("h21(i + vec2("), "fx vnoise hashes lattice corners from whole-number ivec2 sums (issue 2455)")
	var dust_key := "streaks" if LAYERS.on("sparks") else "dust"
	check(int(glass[dust_key]) == 0, "ithar: no floating glints after the core (%d)" % int(glass[dust_key]))
	check(glass.get("pane_web", false) and glass.get("ember") == null, "ithar: cracks use the pane material, not the shared tear overlay")
	# Eclipse
	check(not ecl["prism"], "deathless: no rainbow edge")
	check(int(ecl["plates_before_split"]) > int(today["plates_before_split"]), "deathless: plates peel off before the split (%d against plain %d)" % [ecl["plates_before_split"], today["plates_before_split"]])
	check(ecl["dimmed"], "deathless: the scene dims at its core flash")
	# R389 (issue 1509): the scene dim is Eclipse only
	for r in [today, glass, sun, heg, ash]:
		check(not r["dimmed"], "%s: no scene dim (Eclipse only)" % r["fac"])
	check((ecl["ember"] as Vector3).z > 0.9 if ecl.get("ember") is Vector3 else false, "deathless: its tear is violet")
	# Sunward Crusade
	check(int(sun["pilot_pops"]) >= 3, "voidsworn: a row of weapon fireballs marks the magazine pops before the split (%d)" % sun["pilot_pops"])
	# Hegemony
	# Issue 3139 r5 (RULEBOOK 6.9a): every Meridian death picture is a baked meridian_death card (layers/meridian.gd);
	# arcs are the baked arc flipbook, counted as arc cards.
	var heg_arcs := int(heg["ribbons"]) + (int(heg.get("arcs", 0)) if int(heg.get("merid_arc", 0)) > 0 else 0)
	check(heg_arcs >= int(today["ribbons"]) + 6, "hegemony: arcs jump the gap (%d ribbons and arcs against plain %d)" % [heg_arcs, today["ribbons"]])
	check(int(heg.get("arcs", 0)) >= 6 and int(heg.get("arcs_pinned", 0)) == int(heg.get("arcs", 0)), "hegemony: every arc ran from one piece's torn face to the other's (%d of %d pinned)" % [heg.get("arcs_pinned", 0), heg.get("arcs", 0)])
	check(bool(heg_cold.get("held", false)) and int(heg_cold.get("arcs", 0)) >= 6 and int(heg_cold.get("arcs_pinned", 0)) == int(heg_cold.get("arcs", 0)), "hegemony, cold cut split 1.5 s late: arcs still jump the gap (%d of %d pinned, held %s)" % [heg_cold.get("arcs_pinned", 0), heg_cold.get("arcs", 0), heg_cold.get("held", false)])
	check((heg["ember"] as Vector3).z > 0.9 if heg.get("ember") is Vector3 else false, "hegemony: its tear is blue-white")
	check(int(heg.get("gutter", 0)) == 0, "hegemony: no GUTTER glow ball at the split or on any pop (%d)" % int(heg.get("gutter", 0)))
	check(int(heg.get("merid_drawn", 0)) == 0, "hegemony: no code-drawn Meridian picture, only authored Stage 2 or meridian_death cards (%d)" % int(heg.get("merid_drawn", 0)))
	var me := PILOT.event(PILOT.MERIDIAN)
	check(MERIDIAN.ready() and str(me.get("mode", "")) == "optix-full",
		"hegemony: meridian_death registry is optix-full with all five Option B layers loadable (mode=%s)" % str(me.get("mode", "")))
	for layer in ["arc", "sparks"]:
		var row: Dictionary = me.get("maps", {}).get(layer, {})
		check(int(row.get("pixels", 0)) == 1536, "hegemony: %s map is 1536 px (%d)" % [layer, int(row.get("pixels", 0))])
		check(int(heg.get("merid_" + layer, 0)) >= 1, "hegemony: the death draws the baked %s card (%d)" % [layer, int(heg.get("merid_" + layer, 0))])
	check(int(heg.get("merid_arc_blast", 0)) >= 2, "hegemony: Stage 2 death_meridian_arc_blast drives split and capacitor pops (%d cards)" % int(heg.get("merid_arc_blast", 0)))
	check(float(heg.get("merid_first_presplit_pop_s", INF)) <= 0.45,
		"hegemony: beat 0 fires an early pre-split seam capacitor blast (first at %.3f s)" % float(heg.get("merid_first_presplit_pop_s", INF)))
	check(int(heg.get("merid_arc_peak_simultaneous", 0)) >= 4,
		"hegemony: split and torn-face beats fire clusters of simultaneous bolts (peak %d concurrent)" % int(heg.get("merid_arc_peak_simultaneous", 0)))
	check(int(heg.get("merid_late_arc_bolts", 0)) >= 10,
		"hegemony: late torn-face beats fire multi-bolt clusters (%d bolts across %d beats)" % [int(heg.get("merid_late_arc_bolts", 0)), int(heg.get("ticks", 0))])
	check(PILOT._shader().contains("meridian_cell_range") and PILOT._shader().contains("step(born, scene_t)"),
		"hegemony: pilot shader supports multi-variant arc cell ranges and staggered born gating")
	check(bool(heg.get("merid_flow_ok", false)), "hegemony: sparse layers play frame to frame without optical flow")
	check((heg.get("pilot_missing", []) as Array).is_empty(), "hegemony: zero missing pilot registry layers during death (%s)" % str(heg.get("pilot_missing", [])))
	check(float(heg.get("gap_half_len", INF)) <= float(heg["beam"]) * MERIDIAN.GAP_SHARE + 1e-4,
		"hegemony: the split's discharge stays inside the gap (half length %.2f, beam %.2f)" % [float(heg.get("gap_half_len", INF)), float(heg["beam"])])
	check(float(heg.get("gap_out", INF)) <= 1e-3, "hegemony: the split discharge's ends stay over the hull across the beam (%.3f out)" % float(heg.get("gap_out", INF)))
	var tip: Variant = heg.get("tell_tip")
	check(tip is Vector3 and (tip as Vector3).is_equal_approx(Vector3(MERIDIAN.TIP.r, MERIDIAN.TIP.g, MERIDIAN.TIP.b)), "hegemony: the exact seam tell runs a cyan tip (%s)" % str(tip))
	check(int(heg.get("ticks", 0)) >= 2, "hegemony: late capacitor ticks snap in the drifting halves (%d)" % int(heg.get("ticks", 0)))
	_check_pilot_missing_layer_fails_loudly()
	# Hullbreakers
	check(int(ash["plates_before_split"]) > int(today["plates_before_split"]), "corsair: patch plates tear loose before the split (%d against plain %d)" % [ash["plates_before_split"], today["plates_before_split"]])
	_wreck_caps([ecl, sun, heg, ash], glass, flesh)
	print("FACTION_DEATH failures=%d" % failures)
	quit(1 if failures else 0)


# a stand-in for a cut still running on its worker: it finishes once the test lets it
var _cut_hold := false
func _held_cut() -> void:
	while _cut_hold: OS.delay_msec(2)


func _kill(fac: String, cold := false, saturate := false, cls := "Cruiser", cam_dist := 170.0, force_pop := true, sid := "k") -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 30, 40).normalized() * cam_dist
	var holder := Node3D.new()
	world.add_child(holder)
	var small := cls == "Frigate"
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(10, 2.5, 3.5) if small else Vector3(20, 4, 6)
	box.subdivide_width = 11 if small else 19
	box.subdivide_height = 2 if small else 3
	box.subdivide_depth = 3 if small else 5
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	fx.spr_kinds = {}
	var old_rng = fx.pools.get("rng")
	if old_rng != null and old_rng.mi != null: old_rng.mi.queue_free()
	var spy_rng := SpyRingPool.new(2048, StandardMaterial3D.new(), fx, "spy_rng", POOLS.quad_shape())
	fx.pools["rng"] = spy_rng
	fx.dstate["physics_on"] = true
	fx.add_ship(sid, holder, {"faction": fac, "cls": cls, "size": 0.55 if small else 1.0})
	var s = fx.ship(sid)
	if small:
		if force_pop:
			# Force ARCH_POP so _core_flash definitely runs on every per-faction frigate kill checked for R518.
			s.set_meta("death_arch_force", BEATS.ARCH_POP)
		DEATH.precompute(fx, s)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		fx.step(1.0 / 60.0)
		await process_frame
		if (s.get_meta("cut_job", {}) as Dictionary).get("built", false): break
	var plan: Dictionary = (s.get_meta("cut_job", {}) as Dictionary).get("plan", {})
	var streaks0: int = _emitted(fx, "stk")
	var rings0: int = _emitted(fx, "rng")
	var spr0: int = _emitted(fx, "spr")
	var rib0: int = _emitted(fx, "rib")
	var hold_task := -1
	if cold:
		# the built cut stays in cut_job, but its worker reads as still running until released, so the hull holds its
		# tell past the nominal cut, as a late cold cut does in the game (fx_death._break_up_when_ready)
		if s.has_meta("cut_task"): fx.join_death_cut(int(s.get_meta("cut_task")))
		s.remove_meta("cut_prev")
		_cut_hold = true
		hold_task = WorkerThreadPool.add_task(_held_cut)
		fx._death_cut_tasks[hold_task] = true   # the death code joins it, as it joins a real cut
		s.set_meta("cut_task", hold_task)
	fx.death(sid, "blast")
	var t_kill: float = fx.now
	var seen := {}
	var gas_seen := {}
	var want_reach: float = float(DEATH.CORE_LIGHT_REACH[s.death_tier])
	var want_light_col: Color = DEATH.dcol(s, "light", Color(0.65, 0.75, 0.91))
	var res := {"fac": fac, "cls": cls, "arch": int(s.get_meta("death_arch", -1)), "arch_forced": s.has_meta("death_arch_force"),
		"pics": 0, "styled": 0, "prism": false, "smoke": 0, "body_smoke": 0, "n_frag": int(plan.get("n_frag", 0)),
		"plates_before_split": 0, "dimmed": false, "heat": "none", "streaks": 0, "sprites_before_split": 0, "ribbons": 0, "pilot_pops": 0,
		"seam_hot": false, "seam_ember": false, "seam_off_curve": 0.0,
		"death_front_rings": 0, "core_flash": 0, "core_light": false, "split_gas": 0, "split_gas_layered": true,
		"split_gas_violet": true, "split_gas_tail": false, "split_gas_late_core": 0.0}
	var split_seen := false
	var arcs_seen := 0
	var arcs_pinned := 0
	var core_seen := []   # issue 2419 r5: [intensity, soft_flash] of each core layer body or lobe while it lives
	var split_core_seen := []
	var steps := (3 if small else 7) * 60
	for i in steps:
		if saturate:
			# a busy battle: three counted flashes already in the trailing second, so the death's core flash is refused
			fx._flashes = PackedFloat64Array([fx.now - 0.2, fx.now - 0.45, fx.now - 0.7])
		fx.step(1.0 / 60.0)
		await process_frame
		for ev in fx._lev:
			if is_equal_approx(float(ev[6]), want_reach) and (ev[4] as Color).is_equal_approx(want_light_col) and (bool(ev[7]) or int(ev[5]) == 3):
				res["core_light"] = true
		for n: Node in PICS.all(fx):
			if n is MeshInstance3D and str(n.get_meta("fx_picture_kind", "")) == "core" and not seen.has(-n.get_instance_id()):
				seen[-n.get_instance_id()] = true
				var cm := (n as MeshInstance3D).material_override as ShaderMaterial
				core_seen.append([float(cm.get_shader_parameter("intensity")), float(cm.get_shader_parameter("soft_flash"))])
		if hold_task >= 0 and fx.now >= t_kill + float(s.get_meta("death_timeline").cut) + 1.5:
			res["held"] = not s.has_meta("death_hidden")
			_cut_hold = false
			hold_task = -1
		if fx.get("_dim_t0") != null and float(fx.get("_dim_t0")) >= 0.0: res["dimmed"] = true
		if res.get("tell_tip") == null and s.has_meta("death_tell_mesh") and is_instance_valid(s.get_meta("death_tell_mesh")):
			res["tell_tip"] = ((s.get_meta("death_tell_mesh") as MeshInstance3D).material_override as ShaderMaterial).get_shader_parameter("tip_col")
		if res.get("ember") == null:
			if s.has_meta("death_tell_mesh"):
				var tell := s.get_meta("death_tell_mesh") as MeshInstance3D
				if is_instance_valid(tell):
					res["ember"] = (tell.material_override as ShaderMaterial).get_shader_parameter("pigment")
			for mm in s.meshes:
				if fac == "glasswrights" and is_instance_valid(mm):
					var m := (mm as MeshInstance3D).get_active_material(0) as ShaderMaterial
					var span: Variant = m.get_shader_parameter("glass_web_span") if m != null else null
					if span is Vector2 and span.y > 0.0: res["pane_web"] = true
				if is_instance_valid(mm) and (mm as MeshInstance3D).material_overlay is ShaderMaterial:
					var e = ((mm as MeshInstance3D).material_overlay as ShaderMaterial).get_shader_parameter("ember")
					if e is Vector3: res["ember"] = e
					break
		if not split_seen:
			res["plates_before_split"] = (fx.dstate.get("debris_awake", {}) as Dictionary).size()
			res["sprites_before_split"] = _emitted(fx, "spr") - spr0
			split_seen = s.has_meta("death_hidden")
		for w in fx.dstate.get("wrecks", []):
			if w["id"] != sid: continue
			_read_seam_clock(res, w, fx.now)
			for nd in w["nodes"]:
				if not is_instance_valid(nd): continue
				for child in nd.get_children():
					if not (child is MeshInstance3D): continue
					var is_sunward_s2 := str(child.get_meta("death_vfx_asset", "")) == "death_sunward_core" \
						and str(child.get_meta("death_vfx_role", "")) == "seam_break_blast"
					if not is_sunward_s2 and str(child.get_meta("pilot_kind", "")) != "lw_core_sunward_heavy_hit": continue
					var core_id: int = -child.get_instance_id()
					if seen.has(core_id): continue
					seen[core_id] = true
					var cm := (child as MeshInstance3D).material_override as ShaderMaterial
					if cm == null: continue
					var pair := [float(cm.get_shader_parameter("intensity")), float(cm.get_shader_parameter("soft_flash"))]
					split_core_seen.append(pair)
					core_seen.append(pair)
					if is_sunward_s2 and is_equal_approx(float(child.get_meta("death_core_beat", 0.0)), 1.0):
						res["core_flash"] += 1
						res["pics"] += 1
						res["styled"] += 1
				for child in DEATH._split_gas_cards(nd):
					if not (child is MeshInstance3D) or str(child.get_meta("fx_picture_kind", "")) != "split_gas": continue
					var gm := (child as MeshInstance3D).material_override as ShaderMaterial
					var age: float = fx.now - float(gm.get_shader_parameter("born"))
					if age >= 0.24 and age < 0.8:
						res["split_gas_tail"] = true
						if age < float(gm.get_shader_parameter("core_clip")):
							res["split_gas_late_core"] = maxf(res["split_gas_late_core"], gm.get_shader_parameter("core_power"))
					var gk := "%d|%d" % [child.get_instance_id(), int(child.get_meta("pic_gen", 0))]
					if gas_seen.has(gk): continue
					gas_seen[gk] = true
					res["split_gas"] += 1
					var dims: Vector2 = gm.get_shader_parameter("dimensions")
					var sheath: Vector3 = gm.get_shader_parameter("colour_sheath")
					if not (dims.y > dims.x and gm.get_shader_parameter("split_stream") == true and float(gm.get_shader_parameter("density")) > 0.0):
						res["split_gas_layered"] = false
					if not (sheath.z > sheath.x and sheath.x > sheath.y):
						res["split_gas_violet"] = false
		# each new arc's two ends sit on two different pieces' torn faces in the frame it strikes (within 5 percent of the length)
		var live: Array = s.get_meta("death_arcs", [])
		while arcs_seen < live.size():
			var arc: Array = live[arcs_seen]
			arcs_seen += 1
			var ok: bool = arc[2] != arc[3]
			for e in 2:
				var nd = arc[2 + e]
				if not is_instance_valid(nd): ok = false; continue
				var best := INF
				for q in ((nd as Node3D).get_meta("arc_sites") as PackedVector3Array):
					best = minf(best, (arc[e] as Vector3).distance_to((nd as Node3D).to_global(q)))
				if best > s.hull.L * 0.05: ok = false
			if ok: arcs_pinned += 1
		var live_merid_arcs := 0
		for n: Node in PICS.all(fx):
			if n is MeshInstance3D and n.visible and str(n.get_meta("meridian_layer", "")) == "arc":
				var am := (n as MeshInstance3D).material_override as ShaderMaterial
				if am != null:
					var aborn := float(am.get_shader_parameter("born"))
					var alife := float(am.get_shader_parameter("lifetime"))
					if fx.now >= aborn and fx.now < aborn + alife:
						live_merid_arcs += 1
		res["merid_arc_peak_simultaneous"] = maxi(int(res.get("merid_arc_peak_simultaneous", 0)), live_merid_arcs)
		for n: Node in PICS.all(fx):
			if not (n is MeshInstance3D) or not n.visible or seen.has(n.get_instance_id() * 1000 + int(n.get_meta("pic_gen", 0))): continue
			var nm := String(n.name)
			if not split_seen and (n.get_meta("pilot_kind", "") == "lw_core_sunward_heavy_hit"
					or (str(n.get_meta("death_vfx_asset", "")) == "death_sunward_core"
						and str(n.get_meta("death_vfx_role", "")) == "magazine_pop")):
				res["pilot_pops"] += 1
				seen[n.get_instance_id() * 1000 + int(n.get_meta("pic_gen", 0))] = true
				continue
			var pilot_flash := nm.begins_with("lw_flash_") and str(n.get_meta("pilot_kind", "")) in [
				PILOT.event(PILOT.SUNWARD)["maps"]["flash"]["kind"], PILOT.event(PILOT.GLASS)["maps"]["flash"]["kind"]]
			var shared := n.has_meta("death_core_tier")
			var gas: bool = n.get_meta("fx_picture_kind", "") == "gas"
			# Issue 3139 r5: a Meridian death draws baked meridian_death cards (layers/meridian.gd), never the shared core card.
			var merid := n.has_meta("meridian_layer") or nm.begins_with("meridian_")
			if not (pilot_flash or shared or gas or merid or n.get_meta("pic_key", "").begins_with("fbs|")): continue
			seen[n.get_instance_id() * 1000 + int(n.get_meta("pic_gen", 0))] = true
			var m := (n as MeshInstance3D).material_override as ShaderMaterial
			if m == null: continue
			if merid:
				var layer := str(n.get_meta("meridian_layer", ""))
				if layer == "arc_blast" and str(n.get_meta("death_vfx_asset", "")) == "death_meridian_arc_blast":
					res["pics"] += 1
					res["styled"] += 1
					res["merid_arc_blast"] = int(res.get("merid_arc_blast", 0)) + 1
					if not split_seen:
						var pop_at := float(m.get_shader_parameter("born")) - t_kill
						res["merid_first_presplit_pop_s"] = minf(float(res.get("merid_first_presplit_pop_s", INF)), pop_at)
					if str(n.get_meta("death_vfx_role", "")) == "meridian_split":
						res["core_flash"] += 1
						var hl := float(n.get_meta("meridian_gap_half_len", 0.0))
						res["gap_half_len"] = maxf(float(res.get("gap_half_len", 0.0)), hl)
						var fr: Transform3D = n.get_meta("spawn_frame", s.xf())
						var bar: Vector3 = (n as Node3D).global_position
						var bar_v: Variant = n.get_meta("meridian_gap_bar", bar)
						if bar_v is Vector3: bar = bar_v
						var al := Vector3.FORWARD
						var al_v: Variant = n.get_meta("meridian_tear_along", al)
						if al_v is Vector3: al = al_v.normalized()
						var bx: AABB = s.hull.box
						for e in [-1.0, 1.0]:
							var q: Vector3 = fr.affine_inverse() * (bar + al * hl * e)
							var o := maxf(maxf(bx.position.x - q.x, q.x - bx.end.x), maxf(bx.position.z - q.z, q.z - bx.end.z))
							res["gap_out"] = maxf(float(res.get("gap_out", 0.0)), maxf(o, 0.0))
					continue
				if str(n.get_meta("pilot_kind", "")) != "lw_%s_%s" % [layer, PILOT.MERIDIAN]:
					res["merid_drawn"] = int(res.get("merid_drawn", 0)) + 1
					continue
				res["pics"] += 1
				res["styled"] += 1
				res["merid_" + layer] = int(res.get("merid_" + layer, 0)) + 1
				var want_no_flow := layer != "smoke"
				var flow_match := bool(m.get_shader_parameter("meridian_no_flow")) == want_no_flow \
					and bool(m.get_shader_parameter("meridian_smoke")) == (layer == "smoke") \
					and bool(m.get_shader_parameter("meridian_electric")) == (layer != "smoke")
				res["merid_flow_ok"] = bool(res.get("merid_flow_ok", true)) and flow_match
				if layer == "arc" and split_seen and not (s.get_meta("death_ticks", []) as Array).is_empty():
					res["merid_late_arc_bolts"] = int(res.get("merid_late_arc_bolts", 0)) + 1
				continue
			# The baked arc card on an opened seam (issue 4135) rides its wreck piece and uses this mode too; it is not the shared ball.
			if shared and fac == "meridian" and not n.has_meta("death_vfx_seam_anchored") \
					and m.get_shader_parameter("mode") == SHARED_CORE.GUTTER:
				res["gutter"] = int(res.get("gutter", 0)) + 1
			if gas:
				res["smoke"] += 1
				if float(m.get_shader_parameter("life_s")) == 1.0:
					res["body_smoke"] += 1
				continue
			res["pics"] += 1
			if pilot_flash or (shared and n.get_meta("death_core_beat") == 1.0) or n.get_meta("pic_key", "").begins_with("fbs|"):
				res["core_flash"] += 1
			var hue := LOOK.core(fac)
			if not shared or m.get_shader_parameter("mid_col") == Vector3(hue.r, hue.g, hue.b):
				res["styled"] += 1
			if shared and m.get_shader_parameter("mode") == SHARED_CORE.GLASS: res["prism"] = true
	res["streaks"] = _emitted(fx, "stk") - streaks0
	res["dust"] = fx.spr_kinds.get(SH.TICK_EMBER, 0)
	res["rings"] = _emitted(fx, "rng") - rings0
	res["death_front_rings"] = spy_rng.death_front
	res["core_seen"] = core_seen
	res["split_core_seen"] = split_core_seen
	res["core_refused"] = s.get_meta("ls_core_refused") if s.has_meta("ls_core_refused") else null
	res["ribbons"] = _emitted(fx, "rib") - rib0
	res["ticks"] = (s.get_meta("death_ticks", []) as Array).size()
	res["pilot_missing"] = (fx.dstate.get("pilot_missing_layers", []) as Array).duplicate()
	res["beam"] = float(s.hull.W)
	var arcs: Array = s.get_meta("death_arcs", [])
	res["arcs"] = arcs.size()
	res["arcs_pinned"] = arcs_pinned
	for w in fx.dstate.get("wrecks", []):
		if w["id"] != sid: continue
		for nd in w["nodes"]:
			for c in (nd as Node).find_children("*", "MeshInstance3D", true, false):
				var am: Mesh = (c as MeshInstance3D).mesh
				for k in (am.get_surface_count() if am != null else 0):
					var sm = am.surface_get_material(k)
					if sm is ShaderMaterial and (sm as ShaderMaterial).shader != null and (sm as ShaderMaterial).shader.code.contains("heat_hot"):
						var hh = (sm as ShaderMaterial).get_shader_parameter("heat_hot")
						res["heat"] = "styled" if hh is Vector3 or (hh is Color and not (hh as Color).is_equal_approx(Color(0.95, 0.40, 0.09))) else "today"
						res["cap_kind"] = sm.get_shader_parameter("cap_kind")
						res["scorch_tint"] = (sm.get_shader_parameter("interior_cut") as Basis).z
						res["cap_albedo"] = _rgb(sm.get_shader_parameter("cap_albedo"))
						res["rim_hot"] = _rgb(hh)
						res["rim_cool"] = _rgb(sm.get_shader_parameter("heat_cool"))
	print("FACTION_DEATH ", JSON.stringify(res))
	world.queue_free()
	await process_frame
	return res


# Issue 4135, Phase 2A: the cooling curve itself, at every tail length, the write guard, and the cut cache's key.
func _heat_curve() -> void:
	for tier: String in BREAKUP.TAIL_S:
		var life := BREAKUP.tail(tier)
		check(life >= 8.0 and life <= 14.0, "%s: a torn face's tail is 8 to 14 s (%.0f)" % [tier, life])
	check(BREAKUP.tail("cruiser") == 12.0 and BREAKUP.tail("capital") == 14.0 and BREAKUP.CHIP_TAIL_S == 8.0, "12 s cruiser, 14 s capital, 8 s chips")
	for fac: String in BREAKUP.TABLE:
		var profile := BREAKUP.of(fac)
		for life: float in [8.0, 12.0, 14.0, BREAKUP.CLEAR_LIFE_S, 1.2, 0.2]:
			var falls := true
			var last := 1.0
			var steps := 400
			for i in steps + 1:
				var v := BREAKUP.seam_heat(life * float(i) / float(steps), profile, life)
				falls = falls and v <= last + 1e-6 and v >= 0.0
				last = v
			check(falls and last == 0.0 and BREAKUP.seam_heat(0.0, profile, life) == 1.0 and BREAKUP.seam_heat(-0.1, profile, life) == 0.0,
				"%s: heat only ever falls, from full to dark inside %.1f s" % [fac, life])
		var held := BREAKUP.seam_heat(1.49, profile, 12.0) == 1.0 and BREAKUP.seam_heat(1.49, profile, BREAKUP.CLEAR_LIFE_S) == 1.0
		check(held and is_equal_approx(BREAKUP.seam_heat(2.0, profile, 12.0), float(profile["ember_level"])) and BREAKUP.seam_heat(7.0, profile, 12.0) > 0.15,
			"%s: full heat for 1.5 s, an ember from 2 s, still alight at 7 s on a cruiser" % fac)
	var m := ShaderMaterial.new()
	m.shader = Shader.new()
	m.shader.code = "shader_type spatial;\nuniform float heat = -1.0;\n"
	var sent := {}
	var writes := 0
	var off := 0.0
	var was: Variant = null
	for i in 14 * 15 + 2:
		var v := BREAKUP.seam_heat(float(i) / 15.0, BREAKUP.of("sunward"), 14.0)
		DEATH._send_heat(sent, m, &"heat", v)
		var now: Variant = m.get_shader_parameter("heat")
		if now != was: writes += 1
		was = now
		off = maxf(off, absf(float(now) - v))
	check(DEATH.HEAT_STEP == 1.0 / 64.0 and writes <= 64 and off < DEATH.HEAT_STEP and float(was) == 0.0,
		"a 14 s tail costs %d writes out of 212 looks, never %.4f off, and ends at exactly 0" % [writes, off])
	check(DEATH.disk_inputs({}).get("breakup") == BREAKUP.REVISION and DEATH.CUT_CACHE.CODE.has("res://fx/breakup_profile.gd"),
		"a hull cut under another breakup profile is never served from the disk cache")


# Issue 4135: full heat through the hold, an ember after the drop, and never off the profile's curve by more than one
# unsent step plus one 15 Hz look.
func _read_seam_clock(res: Dictionary, wreck: Dictionary, now: float) -> void:
	var profile := BREAKUP.of(str(wreck["faction"]))
	for m: ShaderMaterial in wreck["mats"]:
		var birth := float(wreck["heat_births"].get(m, INF))
		var heat := float(m.get_shader_parameter("heat"))
		var age := now - birth
		if age < 0.08: continue
		if age < BREAKUP.HOLD_S and is_equal_approx(heat, 1.0): res["seam_hot"] = true
		if age > BREAKUP.DROP_S + 0.1 and heat > 0.0 and heat <= float(profile["ember_level"]): res["seam_ember"] = true
		var life := float(wreck["heat_life"].get(m, wreck["seam_life"]))
		var low := BREAKUP.seam_heat(age, profile, life)
		var high := BREAKUP.seam_heat(maxf(age - 1.0 / 15.0 - 0.03, 0.0), profile, life)
		res["seam_off_curve"] = maxf(res["seam_off_curve"], maxf(low - heat, heat - high) - DEATH.HEAT_STEP)


func _wreck_caps(metal: Array, glass: Dictionary, flesh: Dictionary) -> void:
	# Issue 1991's dark-cap intent: the cold paint is independent of the heat palette and only the lip emits heat.
	var slag: String = DEATH.SLAG
	check(slag.contains("ALBEDO = section_colour") and slag.contains("heat_peak * pow(temperature, cool_pow) * seam * structure")
		and slag.contains("1.0 - finish.w * 0.6") and not slag.contains("grain(") and not slag.contains("face_glow"),
		"R466: the metal seam dims with its heat and deck and bulkhead bands break up the glow without filling the face")
	# Headless can check the emission bound, not the rendered deck contrast. Read the shader's actual tuning defaults.
	var settings := {}
	var uniforms := RegEx.create_from_string("uniform float (heat_peak|cool_pow) = ([0-9.]+);")
	for knob in uniforms.search_all(slag):
		settings[knob.get_string(1)] = float(knob.get_string(2))
	var peak := float(settings.get("heat_peak", INF))
	var cooling := float(settings.get("cool_pow", 0.0))
	var env := Environment.new()
	RENDER_LOOK.apply(env, null, null)
	check(is_equal_approx(peak, 0.55) and is_equal_approx(cooling, BREAKUP.COOL_POW)
		and peak * float(RENDER_LOOK.FX_GAIN.values().max()) < env.glow_hdr_threshold
		and slag.contains("min(hot * glow, vec3(heat_peak)) * fx_gain"),
		"R466: metal seam emission stays below the battle glow threshold and falls to a third at half heat (issue 4135)")
	var paints := {}
	for r in metal:
		var fac: String = r["fac"]
		var paint: Vector3 = r.get("scorch_tint", Vector3.ZERO)
		var hot: Vector3 = r.get("rim_hot", Vector3.ZERO)
		var cool: Vector3 = r.get("rim_cool", Vector3.ZERO)
		paints[paint] = true
		var palette := LOOK.of(fac)
		var pigment: Array = palette.interior.roles.scorched
		check(r.get("cap_kind") == DEATH.CAP_METAL and paint.is_equal_approx(_rgb(pigment)), fac + ": cap uses its own interior pigment")
		# Issue 4135 (Ryan's pick 4A): hot in the faction's own light. Plain metal then ends in dull red; Eclipse stays violet.
		var ember: Variant = BREAKUP.of(fac)["ember"]
		var dull_red: bool = cool.x > cool.y * 5.0 and cool.x > cool.z * 5.0
		check(hot.is_equal_approx(_rgb(LOOK.of(fac).death.rim)) and (cool.is_equal_approx(_rgb(ember)) and dull_red if ember is Color
			else cool.length() < hot.length() * 0.2 and cool.normalized().is_equal_approx(hot.normalized())),
			fac + ": the seam glows in its faction's light and cools to its own ember (%s)" % str(cool))
		check(r["seam_hot"] and r["seam_ember"] and float(r["seam_off_curve"]) <= 0.001,
			fac + ": the seam holds full heat %.1f s, then cools as an ember on the profile's curve (%.3f off)" % [BREAKUP.HOLD_S, float(r["seam_off_curve"])])
	check(paints.size() == metal.size(), "2022: all four metal caps have distinct pigments")
	check(glass.get("cap_kind") == DEATH.CAP_GLASS and glass["seam_hot"] and glass["seam_ember"] and BREAKUP.of("glasswrights")["ember"] == null
		and float(glass["seam_off_curve"]) <= 0.001,
		"ithar: stored light fades without a metal rim. No free glint sprites.")
	var pearl: Vector3 = glass.get("cap_albedo", Vector3.ZERO)
	var glass_inside: Dictionary = LOOK.of("glasswrights")["interior"]
	# RULEBOOK 0.4 (R555, R556): how pale the pearl is is a look number, a sheet warning; the role-table match is the
	# fail. Issue 4048 R3 (Ryan, Order 18B) dimmed the glass role so Glasswright wounds sit inside the hull's own values.
	if pearl[pearl.min_axis_index()] < 0.26:
		print("WARN ithar: the death cap pearl %s is under its 0.26 guide; judge it on the look sheet (R555)" % str(pearl))
	check(pearl.is_equal_approx(_rgb(glass_inside["roles"]["glass"])) and pearl[pearl.min_axis_index()] > 0.0
		and pearl[pearl.max_axis_index()] <= float(glass_inside["wall_max"]) and slag.contains("ALBEDO *= backing ? 0.36 : 1.0"),
		"ithar: the unlit lip and bulkhead use pale pearl glass, not the scorched hull tint")
	check(flesh.get("cap_kind") == DEATH.CAP_FLESH and not flesh["seam_hot"] and not flesh["seam_ember"],
		"chorus: ruptured caps keep flesh and no hot seam")
	var organ: Vector3 = flesh.get("cap_albedo", Vector3.ZERO)
	check(organ.is_equal_approx(_rgb(LOOK.of("chorus")["interior"]["roles"]["organ"])) and organ.x > organ.y and organ.y > organ.z
		and slag.contains("flesh = cap_albedo * mix(") and slag.contains(": flesh;"),
		"chorus: fibres shade crimson-umber organ tissue, with red above green above blue")


func _check_pilot_missing_layer_fails_loudly() -> void:
	var fx = FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high"})
	var pic := PILOT.draw(fx, PILOT.MERIDIAN, "nonexistent_layer", Vector3.ZERO, Vector3.UP, 0.0, 1.0, 0.3, 1.0,
		0.0, false, null, null, Vector3.ZERO, null, true)
	var missed: Array = fx.dstate.get("pilot_missing_layers", [])
	check(pic == null and missed.has("meridian_death/nonexistent_layer") and not fx.notes.is_empty(),
		"PILOT.draw fails loudly when a registry layer is missing (%s)" % str(missed))
	fx.queue_free()


func _rgb(v: Variant) -> Vector3:
	if v is Color: return Vector3(v.r, v.g, v.b)
	if v is Array and v.size() >= 3: return Vector3(v[0], v[1], v[2])
	return v if v is Vector3 else Vector3.ZERO


# sprites, streaks or ribbons drawn so far (a pool's emitted count)
func _emitted(fx, key: String) -> int:
	var pool = fx.pools.get(key) if "pools" in fx else null
	if pool == null: return 0
	if key == "stk" and LAYERS.on("sparks") and fx.pools.has("lsp"):   # issue 2419: the sparks layer's own pool
		return int(pool.get("emitted")) + int(fx.pools["lsp"].emitted)
	return int(pool.get("emitted"))
