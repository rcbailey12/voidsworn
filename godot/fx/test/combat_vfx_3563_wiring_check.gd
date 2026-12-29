extends SceneTree
# Issue 3563 / Issue 3569 (Combat VFX Stage 2): verify all 7 signed-off RTX 5080 Cycles
# flipbook atlases and manifest exist with exact R3/R4 source commits, load cleanly as
# 2048x2048 Texture2D resources with lazy texture caching, warm up with zero late shaders,
# wire into all 7 live combat playback paths with intended blend modes and normal maps,
# enforce exact per-event draw counts (zero duplicate byte-identical alias draws) across
# normal, low-quality, and reduced-flashing modes, and tear down cleanly with clear_static().

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const MUZZLE_LAYER := preload("res://fx/layers/muzzle.gd")
const IMPACT_LAYER := preload("res://fx/layers/impact.gd")
const SHIELD_LAYER := preload("res://fx/layers/shield.gd")
const STATUS_TICK := preload("res://fx/fx_status_tick.gd")

const R3_COMMIT := "4e2cc70d9bc6b5ae380bad3273261bc56d1fb740"
const R4_COMMIT := "c08387ab03e2a3bf71dbd036c65e15af039e8349"
const R3_ASSETS := [
	"wpn_impact_kinetic_core",
	"wpn_impact_energy_core",
	"wpn_muzzle_flash_heavy",
	"shield_impact_ripple",
]
const R4_ASSETS := [
	"shield_break_shatter",
	"wpn_trail_exhaust_plume",
	"heavy_hit_breach_plume",
]

var failures := 0


func _init() -> void:
	GUARD.arm(self, "combat_vfx_3563_wiring_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("  ok: " + msg)


func _box_ship(world: Node3D, fx: FX, sid: String, faction: String, pos: Vector3, shielded := false):
	var body := Node3D.new()
	world.add_child(body)
	body.position = pos
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(18.0, 4.0, 6.0)
	mi.mesh = bm
	body.add_child(mi)
	fx.add_ship(sid, body, {"faction": faction, "cls": "Cruiser", "size": 0.9, "meshes": [mi], "shielded": shielded})
	return fx.ship(sid)


func _collect_combat_nodes(root_node: Node, out: Dictionary) -> void:
	for child in root_node.get_children():
		if child is MeshInstance3D and child.visible and child.has_meta("combat_vfx_asset"):
			var aid := String(child.get_meta("combat_vfx_asset"))
			var m := child.material_override as ShaderMaterial
			if m != null and m.shader != null:
				var unm: Variant = m.get_shader_parameter("use_normal_map")
				var sf: Variant = m.get_shader_parameter("soft_flash")
				out[aid] = {
					"name": String(child.name),
					"blend": String(child.get_meta("combat_vfx_blend", "")),
					"is_add": m.shader.code.contains("blend_add"),
					"has_cell_uv": m.shader.code.contains("cell_uv("),
					"atlas": m.get_shader_parameter("atlas") as Texture2D,
					"motion": m.get_shader_parameter("motion") as Texture2D,
					"thickness": m.get_shader_parameter("thickness") as Texture2D,
					"normal_atlas": m.get_shader_parameter("normal_atlas") as Texture2D,
					"use_normal_map": float(unm) if unm != null else -1.0,
					"soft_flash": float(sf) if sf != null else -1.0,
				}
		_collect_combat_nodes(child, out)


func _sample_draw_ids(root_node: Node, combat_ids: Dictionary, legacy_ids: Dictionary, soft_flags: Dictionary,
		combat_spans := {}, frame_counts := {}) -> void:
	for child in root_node.get_children():
		if child is MeshInstance3D and child.visible and not child.is_queued_for_deletion():
			var sig := "%d:%d" % [child.get_instance_id(), int(child.get_meta("pic_gen", 0))]
			if child.has_meta("combat_vfx_asset"):
				var aid := String(child.get_meta("combat_vfx_asset"))
				var bucket: Dictionary = combat_ids.get_or_add(aid, {})
				bucket[sig] = true
				frame_counts[aid] = int(frame_counts.get(aid, 0)) + 1
				var m := child.material_override as ShaderMaterial
				if m != null:
					var sf: Variant = m.get_shader_parameter("soft_flash")
					soft_flags[aid] = float(sf) if sf != null else -1.0
					var smap: Dictionary = combat_spans.get_or_add(aid, {})
					if not smap.has(sig):
						smap[sig] = [float(m.get_shader_parameter("born")), float(m.get_shader_parameter("lifetime"))]
			elif String(child.name).begins_with("fx_weapon_"):
				var pk := String(child.get_meta("pic_key", ""))
				var kind := pk.trim_prefix("wgas_add|").trim_prefix("wgas|")
				if kind.is_empty():
					kind = String(child.name).trim_prefix("fx_weapon_")
				var lbucket: Dictionary = legacy_ids.get_or_add(kind, {})
				lbucket[sig] = true
		_sample_draw_ids(child, combat_ids, legacy_ids, soft_flags, combat_spans, frame_counts)


func _count(map: Dictionary, key: String) -> int:
	return (map.get(key, {}) as Dictionary).size()


func _sum_keys(map: Dictionary, keys: Array) -> int:
	var total := 0
	for k in keys:
		total += _count(map, String(k))
	return total


func _check_manifest_and_atlases() -> void:
	_check(FileAccess.file_exists(COMBAT_VFX.MANIFEST_PATH), "Stage 2 combat manifest exists")
	var raw := FileAccess.get_file_as_string(COMBAT_VFX.MANIFEST_PATH)
	var parsed: Variant = JSON.parse_string(raw)
	_check(parsed is Dictionary, "Stage 2 combat manifest parses as JSON object")
	if not (parsed is Dictionary):
		return
	var manifest: Dictionary = parsed
	_check(String(manifest.get("mode", "")) == "rtx-5080-cycles", "manifest records mode=rtx-5080-cycles")
	_check(String(manifest.get("render_backend", "")) == "OPTIX", "manifest records render_backend=OPTIX")
	var devices: Array = manifest.get("render_devices", [])
	_check(devices.has("NVIDIA GeForce RTX 5080"), "manifest records NVIDIA GeForce RTX 5080")
	var commits: Dictionary = manifest.get("source_commits", {})
	_check(String(commits.get("run3_locked", "")) == R3_COMMIT, "manifest pins run3_locked commit " + R3_COMMIT)
	_check(String(commits.get("run4_approved", "")) == R4_COMMIT, "manifest pins run4_approved commit " + R4_COMMIT)
	var assets: Dictionary = manifest.get("assets", {})
	_check(assets.size() == 7, "manifest lists all 7 Stage 2 combat VFX assets")

	for asset_id in COMBAT_VFX.ASSET_IDS:
		var aentry: Dictionary = assets.get(asset_id, {})
		var want_commit := R3_COMMIT if asset_id in R3_ASSETS else R4_COMMIT
		_check(String(aentry.get("source_commit", "")) == want_commit,
			"%s manifest entry pins exact source_commit %s" % [asset_id, want_commit.substr(0, 8)])
		_check(COMBAT_VFX.has_asset(asset_id), asset_id + " passes COMBAT_VFX.has_asset()")
		var spec: Dictionary = COMBAT_VFX.SPECS[asset_id]
		var channels: Array = ["color", "flow", "thickness"]
		if bool(spec["has_normal"]):
			channels.append("normal")
		for ch in channels:
			var path := COMBAT_VFX.atlas_path(asset_id, ch)
			var tex := load(path) as Texture2D
			_check(tex != null and tex.get_width() == 2048 and tex.get_height() == 2048,
				"%s %s loads as 2048x2048 Texture2D" % [asset_id, ch])
		var color_abs := ProjectSettings.globalize_path(COMBAT_VFX.atlas_path(asset_id, "color"))
		var img := Image.load_from_file(color_abs)
		var filled := 0
		var active_tiles := 0
		if img != null and not img.is_empty():
			img.convert(Image.FORMAT_RGBA8)
			var data := img.get_data()
			var w := img.get_width()
			var tile := w / 4
			for f in 16:
				var ox := (f % 4) * tile
				var oy := (f / 4) * tile
				var tile_hit := 0
				for y in range(0, tile, 8):
					var row := ((oy + y) * w + ox) * 4
					for x in range(0, tile, 8):
						if data[row + x * 4 + 3] > 10:
							tile_hit += 1
				filled += tile_hit
				if tile_hit >= 40:
					active_tiles += 1
		_check(filled > 1000 and active_tiles >= 10,
			"%s color atlas has non-empty 4x4 fill (samples=%d, active_tiles=%d/16)" % [asset_id, filled, active_tiles])


func _check_event_counts_for_mode(mode_label: String, quality: String, calm: bool) -> void:
	var want_canon := 0 if quality == "low" else 1
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 95.0, 105.0), Vector3.ZERO)
	cam.current = true
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": quality, "reduce_flashing": calm, "shake": 0.0, "seed": 3563, "director": false})
	var att = _box_ship(world, fx, "att_" + mode_label, "sunward", Vector3(-36.0, 0.0, 0.0), false)
	var tgt = _box_ship(world, fx, "tgt_" + mode_label, "sunward", Vector3(12.0, 0.0, 0.0), false)
	var tgt_sh = _box_ship(world, fx, "sh_" + mode_label, "meridian", Vector3(12.0, 0.0, 24.0), true)
	var faction_targets := {
		"sunward": tgt,
		"meridian": _box_ship(world, fx, "heg_" + mode_label, "meridian", Vector3(12.0, 0.0, -24.0), false),
		"hullbreakers": _box_ship(world, fx, "cor_" + mode_label, "hullbreakers", Vector3(12.0, 0.0, -48.0), false),
		"glasswrights": _box_ship(world, fx, "ith_" + mode_label, "glasswrights", Vector3(12.0, 0.0, 48.0), false),
		"eclipse": _box_ship(world, fx, "dth_" + mode_label, "eclipse", Vector3(12.0, 0.0, 72.0), false),
		"chorus": _box_ship(world, fx, "chr_" + mode_label, "chorus", Vector3(12.0, 0.0, -72.0), false),
	}

	# Helper to step a short window and capture unique draw IDs, [born, life] spans, and max concurrency
	var run_event := func(trigger: Callable, steps := 45) -> Dictionary:
		var cids := {}
		var lids := {}
		var sflags := {}
		var spans := {}
		var max_conc := {}
		trigger.call()
		for _i in steps:
			fx.step(0.02)
			var fcounts := {}
			_sample_draw_ids(world, cids, lids, sflags, spans, fcounts)
			for aid in fcounts:
				max_conc[aid] = maxi(int(max_conc.get(aid, 0)), int(fcounts[aid]))
		# Advance past lifetimes so pooled nodes cleanly return before next event
		for _j in 90:
			fx.step(0.03)
		return {"c": cids, "l": lids, "s": sflags, "spans": spans, "conc": max_conc}

	# A. Default heavy muzzle (_muzzle_blast)
	var r_muz_def: Dictionary = run_event.call(func() -> void:
		WEAP._muzzle_blast(fx, Vector3(-30.0, 0.0, 0.0), Vector3.RIGHT, fx.now + 0.02, Color(1.0, 0.65, 0.25), 1.0, 24.0, 3, att))
	var c_muz_def := _count(r_muz_def["c"], "wpn_muzzle_flash_heavy")
	var l_muz_def := _sum_keys(r_muz_def["l"], ["muzzle", "lw_muzzle_tongue_macro"])
	_check(c_muz_def == want_canon and l_muz_def == 0,
		"[%s] default heavy muzzle: canonical=%d (want %d), legacy_aliases=%d (want 0)" % [mode_label, c_muz_def, want_canon, l_muz_def])
	if want_canon == 1:
		_check(is_equal_approx(float(r_muz_def["s"].get("wpn_muzzle_flash_heavy", -1.0)), 1.0 if calm else 0.0),
			"[%s] default heavy muzzle soft_flash=%s" % [mode_label, str(1.0 if calm else 0.0)])

	# B. Layer-split heavy muzzle (muzzle.gd:blast)
	var r_muz_lay: Dictionary = run_event.call(func() -> void:
		MUZZLE_LAYER.blast(fx, Vector3(-30.0, 0.0, 0.0), Vector3.RIGHT, fx.now + 0.02, Color(1.0, 0.65, 0.25), 1.0, 24.0, 3, att))
	var c_muz_lay := _count(r_muz_lay["c"], "wpn_muzzle_flash_heavy")
	var l_muz_lay := _sum_keys(r_muz_lay["l"], ["muzzle", "lw_muzzle_tongue_macro"])
	var ring_muz_lay := _count(r_muz_lay["l"], "lw_muzzle_ring")
	var want_ring := 0 if (quality == "low" or calm) else 1
	_check(c_muz_lay == want_canon and l_muz_lay == 0 and ring_muz_lay == want_ring,
		"[%s] muzzle.gd:blast: canonical=%d (want %d), legacy_aliases=%d (want 0), lw_muzzle_ring=%d (want %d)" % [
			mode_label, c_muz_lay, want_canon, l_muz_lay, ring_muz_lay, want_ring])

	# C. Kinetic macro hull hit (_shell_hit + impact.gd:contact -> zero duplicate "impact" alias)
	var r_kin: Dictionary = run_event.call(func() -> void:
		var tg_k := {"p": Vector3(8.0, 0.5, 0.0), "n": Vector3.LEFT}
		WEAP._shell_hit(fx, "macro", 2, tgt, tg_k, fx.now + 0.02, Color(1.0, 0.6, 0.2), Vector3.RIGHT, 1.0)
		IMPACT_LAYER.contact(fx, WEAP, "macro", 2, tgt, tg_k, fx.now + 0.02, Color(1.0, 0.6, 0.2), Vector3.RIGHT, 1.0))
	var c_kin := _count(r_kin["c"], "wpn_impact_kinetic_core")
	var l_kin := _count(r_kin["l"], "impact")
	_check(c_kin == want_canon and l_kin == 0,
		"[%s] kinetic macro hit + impact.gd:contact: canonical=%d (want %d), legacy_impact_alias=%d (want 0)" % [
			mode_label, c_kin, want_canon, l_kin])

	# D. Energy plasma hull hit (_energy_hit)
	var r_eng: Dictionary = run_event.call(func() -> void:
		var tg_e := {"p": Vector3(8.0, 0.5, 0.0), "n": Vector3.LEFT}
		WEAP._energy_hit(fx, "plasma", 2, tgt, tg_e, fx.now + 0.02, Color(0.35, 0.85, 1.0), Vector3.RIGHT, 1.0))
	var c_eng := _count(r_eng["c"], "wpn_impact_energy_core")
	_check(c_eng == want_canon,
		"[%s] energy plasma hit: canonical=%d (want %d)" % [mode_label, c_eng, want_canon])

	# E. Ordinary shield block (non-breaking -> 0 shatter, and no ripple picture since issue 4149: the cage draws the wave)
	var r_sh: Dictionary = run_event.call(func() -> void:
		var pt: Dictionary = tgt_sh.shield_point(tgt_sh.root.global_position + Vector3(-30.0, 1.0, 0.0))
		WEAP._shield_impact(fx, "torp", 3, tgt_sh, pt, fx.now + 0.02, Vector3.RIGHT, 1.0, 0.0, true, false, false, false, Color.WHITE, 0.4, false))
	var c_sh := _count(r_sh["c"], "shield_impact_ripple")
	var c_sh_brk := _count(r_sh["c"], "shield_break_shatter")
	_check(c_sh == 0 and c_sh_brk == 0,
		"[%s] ordinary shield block: ripple=%d (want 0), shatter=%d (want 0)" % [mode_label, c_sh, c_sh_brk])

	# F. Full breaking-torpedo volley (impact beat + 1.225 s collapse beat together -> exactly 1 canonical shatter, 0 lw_shield_break_hex)
	tgt_sh._fail_look = 2
	var r_brk: Dictionary = run_event.call(func() -> void:
		var res := fx.volley("att_" + mode_label, "torp", "sh_" + mode_label, {
			"weapon_id": "torp",
			"shots": [true],
			"hits": [{"shield": 12, "hull": 0, "section": "mid", "crit": false}],
			"break_k": 0,
		})
		var imps: Array = res.get("impacts", [])
		var hpts: Array = res.get("hit_pts", [])
		var imp_dt := float(imps[0]) if not imps.is_empty() else 1.2
		var lp: Vector3 = hpts[0] if not hpts.is_empty() else Vector3.INF
		fx.later(fx.now + imp_dt, func() -> void: tgt_sh.shield_break(fx, 1, lp)), 210)
	var c_brk_rip := _count(r_brk["c"], "shield_impact_ripple")
	var c_brk := _count(r_brk["c"], "shield_break_shatter")
	var l_brk := _count(r_brk["l"], "lw_shield_break_hex")
	_check(c_brk_rip == 0 and c_brk == want_canon and l_brk == 0,
		"[%s] breaking torpedo (impact + collapse beats): ripple=%d (want 0), shatter=%d (want %d), legacy_hex_alias=%d (want 0)" % [
			mode_label, c_brk_rip, c_brk, want_canon, l_brk])

	if quality == "high":
		for look in [0, 1]:
			tgt_sh._fail_look = look
			var alt: Dictionary = run_event.call(func() -> void: tgt_sh.shield_break(fx, 1), 100)
			var count := _count(alt["c"], "shield_break_shatter")
			_check(count == 1 and _count(alt["l"], "lw_shield_break_hex") == 0,
				"[%s] Meridian %s: exactly one shatter (got %d)" % [mode_label, tgt_sh.FAIL_LOOKS[look], count])
		tgt_sh._fail_look = 2

	# G. Live Sunward torpedo volley (hatch -> ignition -> flight -> impact: zero alias overlaps, zero active lifetime overlap)
	var r_torp: Dictionary = run_event.call(func() -> void:
		fx.volley("att_" + mode_label, "torp", "tgt_" + mode_label, {
			"weapon_id": "torp",
			"shots": [true],
			"hits": [{"shield": 0, "hull": 14, "section": "mid", "crit": false}],
		}), 155)
	var c_torp := _count(r_torp["c"], "wpn_trail_exhaust_plume")
	var l_torp := _sum_keys(r_torp["l"], [
		"lw_trail_exhaust_torp",
		"lw_trail_exhaust_rockets",
		"lw_muzzle_puff_torp",
		"lw_muzzle_backblast_torp",
		"lw_muzzle_kick_torp",
		"lw_muzzle_kick_rockets",
	])
	if quality == "low":
		_check(c_torp == 0 and l_torp == 0,
			"[%s] live Sunward torpedo volley: canonical=%d (want 0), legacy_exhaust_aliases=%d (want 0)" % [
				mode_label, c_torp, l_torp])
	else:
		var spans: Array = (r_torp["spans"].get("wpn_trail_exhaust_plume", {}) as Dictionary).values()
		spans.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
		var min_margin := INF
		for bi in range(1, spans.size()):
			var prev_end := float(spans[bi - 1][0]) + float(spans[bi - 1][1])
			var next_start := float(spans[bi][0])
			min_margin = minf(min_margin, next_start - prev_end)
		var max_c := int((r_torp["conc"] as Dictionary).get("wpn_trail_exhaust_plume", 0))
		var no_overlap := spans.size() >= 2 and min_margin >= -1e-4 and max_c <= 1
		_check(c_torp >= 2 and l_torp == 0 and no_overlap,
			"[%s] live Sunward torpedo volley: canonical=%d (>=2), legacy_exhaust_aliases=%d (want 0), min_life_gap=%.3fs (>=0), max_concurrent=%d (<=1)" % [
				mode_label, c_torp, l_torp, min_margin if min_margin < INF else -1.0, max_c])

	# H. Heavy breach hit + crit on same contact dict (_big_hit + _crit -> dedup to exactly 1 breach plume)
	var r_br: Dictionary = run_event.call(func() -> void:
		var tg_b := {"p": Vector3(8.0, 0.5, 0.0), "n": Vector3.LEFT}
		WEAP._big_hit(fx, tgt, tg_b, fx.now + 0.02, 1.0, Color(1.0, 0.55, 0.15), false, "torp", false, {"hull": 14, "crit": true})
		WEAP._crit(fx, tgt, tg_b, fx.now + 0.14, 1.0, Color(1.0, 0.55, 0.15), 3, false))
	var c_br := _count(r_br["c"], "heavy_hit_breach_plume")
	_check(c_br == want_canon,
		"[%s] heavy breach (_big_hit + _crit dedup): canonical=%d (want %d)" % [mode_label, c_br, want_canon])

	# I. Faction hull material gating: metallic hulls get wpn_impact_kinetic_core + heavy_hit_breach_plume;
	# Glasswright (ithar), Eclipse (deathless), and Chorus (chorus) spawn 0 orange metal kinetic/breach bakes.
	for fac in ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse", "chorus"]:
		var fship = faction_targets[fac]
		var is_metal: bool = fac in ["sunward", "meridian", "hullbreakers"]
		var want_fac := want_canon if is_metal else 0
		var r_fac_macro: Dictionary = run_event.call(func() -> void:
			var tg_f := {"p": fship.root.global_position + Vector3(-4.0, 0.5, 0.0), "n": Vector3.LEFT}
			WEAP._shell_hit(fx, "macro", 3, fship, tg_f, fx.now + 0.02, Color(1.0, 0.6, 0.2), Vector3.RIGHT, 1.0))
		var c_fac_kin := _count(r_fac_macro["c"], "wpn_impact_kinetic_core")
		var c_fac_br := _count(r_fac_macro["c"], "heavy_hit_breach_plume")
		_check(c_fac_kin == want_fac and c_fac_br == want_fac,
			"[%s] heavy macro on %s hull: kinetic=%d (want %d), breach=%d (want %d)" % [
				mode_label, fac, c_fac_kin, want_fac, c_fac_br, want_fac])
		var r_fac_gauss: Dictionary = run_event.call(func() -> void:
			var tg_g := {"p": fship.root.global_position + Vector3(-4.0, 0.5, 0.0), "n": Vector3.LEFT}
			WEAP._gauss_punch(fx, fship, tg_g, fx.now + 0.02, Vector3.RIGHT, Color(0.7, 0.85, 1.0), 1.0, 3))
		var c_fac_gkin := _count(r_fac_gauss["c"], "wpn_impact_kinetic_core")
		var l_fac_gimp := _count(r_fac_gauss["l"], "impact")
		_check(c_fac_gkin == want_fac and (is_metal or l_fac_gimp == 0),
			"[%s] gauss punch on %s hull: kinetic=%d (want %d), legacy_impact=%d" % [
				mode_label, fac, c_fac_gkin, want_fac, l_fac_gimp])

	fx.release()
	world.queue_free()


func _check_exhaust_requests(fx: FX) -> void:
	var plume := "wpn_trail_exhaust_plume"
	var path := COMBAT_VFX.atlas_path(plume, "color")
	var enabled: bool = fx.quality != "low"
	_check(COMBAT_VFX.wanted_assets(fx).has(plume) == enabled, fx.quality + " unknown roster")
	for faction: String in ["meridian", "chorus", "eclipse", "sunward", "hullbreakers", "glasswrights"]:
		var ship := FX.SHIP.new()
		ship.faction = faction
		var star := faction == "glasswrights"
		var gun := "startorp" if star else ("htorp" if faction == "hullbreakers" else "torp")
		for guns: Array in [[], [[faction, "torp", gun]], [[faction, "battery", "battery"]]]:
			var want: bool = enabled and not star and (guns.is_empty() or guns[0][2] == gun)
			var label := "%s %s %s" % [fx.quality, faction, str(guns)]
			ship.set_meta("warm_weapons", guns)
			fx.ships["one"] = ship
			_check(COMBAT_VFX.warm_paths_for(fx).has(path) == want, label + " opening plume")
			fx.ships["one"] = {"faction": "glasswrights" if want else "sunward"}
			_check(COMBAT_VFX.warm_paths_for(fx, [faction], guns).has(path) == want, label + " arrival plume")
	fx.ships.clear()
	_check(COMBAT_VFX.wanted_assets(fx, [], [["glasswrights", "torp", "htorp"]]).has(plume) == enabled,
		"resolved rockets use exhaust even without a powered faction hint")


func _run() -> void:
	_check_manifest_and_atlases()

	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 95.0, 105.0), Vector3.ZERO)
	cam.current = true

	# Verify Low quality warmup skips loading/caching all 25 Stage 2 combat VFX textures
	var fx_low := FX.new()
	world.add_child(fx_low)
	fx_low.manual = true
	fx_low.setup({"camera": cam, "quality": "low", "shake": 0.0, "seed": 3563, "director": false})
	_check_exhaust_requests(fx_low)
	await fx_low.warmup(cam, 0)
	var low_cache: Dictionary = fx_low.dstate.get("combat_vfx_textures", {})
	_check(low_cache.is_empty(), "low-quality warmup caches 0 Stage 2 combat VFX textures (got %d)" % low_cache.size())
	fx_low.release()
	fx_low.free()

	HULL.reset_late()
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "high", "shake": 0.0, "seed": 3563, "director": false})
	_check_exhaust_requests(fx)
	await fx.warmup(cam, 0)
	_check(HULL.late_watch and HULL.late_shader_count() == 0, "warmup primes Stage 2 combat VFX shaders with 0 late shaders")

	# Verify lazy texture cache populated during warmup and returns exact cached instances on repeat builds
	var tex_cache: Dictionary = fx.dstate.get("combat_vfx_textures", {})
	_check(tex_cache.size() == 25, "combat_vfx_textures caches all 25 atlas Texture2D resources (got %d)" % tex_cache.size())
	var m1 := COMBAT_VFX.material(fx, "shield_break_shatter")
	var m2 := COMBAT_VFX.material(fx, "shield_break_shatter")
	_check(m1.get_shader_parameter("atlas") == m2.get_shader_parameter("atlas")
		and m1.get_shader_parameter("normal_atlas") == m2.get_shader_parameter("normal_atlas"),
		"lazy _cached_tex reuses identical Texture2D instances across material builds")

	var att_sun = _box_ship(world, fx, "att_sun", "sunward", Vector3(-42.0, 0.0, 0.0), false)
	var att_cor = _box_ship(world, fx, "att_cor", "hullbreakers", Vector3(-42.0, 0.0, 26.0), false)
	var tgt_hull = _box_ship(world, fx, "tgt_hull", "sunward", Vector3(14.0, 0.0, 0.0), false)
	var tgt_shield = _box_ship(world, fx, "tgt_shield", "meridian", Vector3(14.0, 0.0, 26.0), true)

	var seen := {}

	# 1. Heavy macro volley on hull -> exercises wpn_muzzle_flash_heavy + wpn_impact_kinetic_core + heavy_hit_breach_plume
	fx.volley("att_sun", "battery", "tgt_hull", {
		"weapon_id": "hbattery",
		"shots": [true, true],
		"hits": [
			{"shield": 0, "hull": 14, "section": "mid", "crit": true},
			{"shield": 0, "hull": 10, "section": "fore", "crit": false},
		],
	})

	# 2. Plasma + lance volleys on hull -> exercises wpn_impact_energy_core
	fx.volley("att_sun", "battery", "tgt_hull", {
		"weapon_id": "hturbo",
		"shots": [true],
		"hits": [{"shield": 0, "hull": 9, "section": "mid", "crit": false}],
	})
	fx.volley("att_sun", "lance", "tgt_hull", {
		"weapon_id": "lance",
		"shots": [true],
		"hits": [{"shield": 0, "hull": 12, "section": "aft", "crit": false}],
	})

	# 3. Torpedo + rocket volleys -> exercises wpn_trail_exhaust_plume + heavy_hit_breach_plume
	fx.volley("att_cor", "torp", "tgt_hull", {
		"weapon_id": "htorp",
		"shots": [true],
		"hits": [{"shield": 0, "hull": 12, "section": "mid", "crit": false}],
	})
	fx.volley("att_sun", "torp", "tgt_hull", {
		"weapon_id": "torp",
		"shots": [true],
		"hits": [{"shield": 0, "hull": 16, "section": "mid", "crit": false}],
	})

	# 4. Shield hit + shield break -> exercises shield_break_shatter; the shield coming back up -> shield_impact_ripple
	var spt: Dictionary = tgt_shield.shield_point(tgt_shield.root.global_position + Vector3(-35.0, 2.0, 0.0))
	var spr0: int = fx.pools["spr"].emitted
	var stk0: int = fx.pools["stk"].emitted
	var rib0: int = fx.pools["rib"].emitted
	WEAP._shield_impact(fx, "macro", 3, tgt_shield, spt.duplicate(), fx.now + 0.04, Vector3.RIGHT, 1.0, 0.0, false, false, false, false, Color.WHITE, 0.35, false)
	tgt_shield.shield_break(fx, 1, spt["local"])
	_check(fx.pools["spr"].emitted == spr0 and fx.pools["stk"].emitted == stk0 and fx.pools["rib"].emitted == rib0,
		"shield impact and shield break emit zero legacy code sprites, streaks or ribbons")
	_check(STATUS_TICK.shield_regen_pulse(fx, tgt_shield, ""), "the shield recharge cue plays")

	for _step in 160:
		fx.step(0.025)
		_collect_combat_nodes(world, seen)

	_check(HULL.late_shader_count() == 0, "all 7 live Stage 2 combat VFX paths create 0 late shaders (got %d)" % HULL.late_shader_count())

	for asset_id in COMBAT_VFX.ASSET_IDS:
		var spec: Dictionary = COMBAT_VFX.SPECS[asset_id]
		var want_add := String(spec["blend"]) == "add"
		var want_norm := bool(spec["has_normal"])
		var rec: Dictionary = seen.get(asset_id, {})
		_check(not rec.is_empty(), "live combat path spawned Stage 2 flipbook " + asset_id)
		if rec.is_empty():
			continue
		_check(bool(rec["has_cell_uv"]), asset_id + " uses 4x4 cell_uv flipbook stepping")
		_check(bool(rec["is_add"]) == want_add,
			"%s uses expected blend mode (%s)" % [asset_id, "blend_add" if want_add else "blend_mix volumetric"])
		var atex: Texture2D = rec["atlas"]
		var mtex: Texture2D = rec["motion"]
		var ttex: Texture2D = rec["thickness"]
		var ntex: Texture2D = rec["normal_atlas"]
		_check(atex != null and atex.resource_path == COMBAT_VFX.atlas_path(asset_id, "color"),
			asset_id + " binds canonical color atlas")
		_check(mtex != null and mtex.resource_path == COMBAT_VFX.atlas_path(asset_id, "flow"),
			asset_id + " binds canonical optical-flow atlas")
		_check(ttex != null and ttex.resource_path == COMBAT_VFX.atlas_path(asset_id, "thickness"),
			asset_id + " binds canonical thickness atlas")
		if want_norm:
			_check(ntex != null and ntex.resource_path == COMBAT_VFX.atlas_path(asset_id, "normal")
				and is_equal_approx(float(rec["use_normal_map"]), 1.0),
				asset_id + " binds canonical normal atlas with use_normal_map=1.0")
		else:
			_check(ntex != null and is_equal_approx(float(rec["use_normal_map"]), 0.0),
				asset_id + " disables normal_atlas sampling cleanly (use_normal_map=0.0)")

	# 5. Pool reuse test: recycle a normal-mapped combat flipbook and verify non-texture uniforms are re-applied.
	var reuse_t: float = fx.now + 0.02
	COMBAT_VFX.shield_break(fx, Vector3(0.0, 4.0, 0.0), Vector3.UP, reuse_t, 1.0, Color(0.4, 0.8, 1.0), 3.0, 0.50)
	var reused_seen := {}
	for _rstep in 8:
		fx.step(0.025)
		_collect_combat_nodes(world, reused_seen)
	var rrec: Dictionary = reused_seen.get("shield_break_shatter", {})
	_check(not rrec.is_empty() and is_equal_approx(float(rrec.get("use_normal_map", -1.0)), 1.0),
		"recycled pooled shield_break_shatter re-applies use_normal_map=1.0 cleanly")

	_check(att_sun != null and att_cor != null and tgt_hull != null, "combat test hulls stayed valid through volley window")

	fx.release()
	world.queue_free()
	await process_frame

	# 6. Per-event exact draw-count matrix across normal, low-quality, and reduced-flashing modes
	_check_event_counts_for_mode("normal", "high", false)
	_check_event_counts_for_mode("low", "low", false)
	_check_event_counts_for_mode("reduced_flashing", "high", true)
	await process_frame

	FX.clear_static()
	COMBAT_VFX.clear_static()
	HULL.reset_late()
	print("COMBAT_VFX_3563_WIRING %s: %d/7 assets verified, %d failures" % [
		"PASS" if failures == 0 else "FAIL", seen.size(), failures])
	quit(1 if failures > 0 else 0)
