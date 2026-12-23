extends SceneTree

# Issue 4347 (Post-Export-5 FX Shader, Trail Plume, Lint & Audio Hygiene; Refs #4211, Refs #4255):
#   1. SMOKE_LIGHT vertex hoisting + out-of-range early-out + visual parity + live production shader-bank manifest parity.
#   2. Moving-ship engine TRAIL ribbon samples plume_fields across all 6 factions (shared material + null-mat fallback)
#      with clean compile, zero late shaders, and live motion update.
#   3. authored_fx_allow.json hygiene: valid JSON, zero pruned stale entries (DEATH_PARTICLES, render_synth.js,
#      retired cues.json synth takes, unused allowlist rows for fx_death.gd SLAG, map3d_system.gd hollow_sun/wreck_scraps,
#      map3d.gd _dead_hull), and narrowed per-kind counts preserved.
#   4. Audio clip hygiene on godot/audio/clips/index.json: 100% disk presence, 0 unindexed orphan .ogg files, 100%
#      caller coverage across cues.json + dynamic runtime sets, 0 non-empty synth arrays in cues.json, and headless Sfx load.
# Run: godot --headless --path godot --script res://fx/test/fx_polish_4211_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const VERTEX_PROBE := preload("res://tools/ci/vertex_probe.gd")
const BUILD_ASSETS := preload("res://render/build_assets.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const COMBAT := preload("res://fx/fx_combat_vfx.gd")
const CORE := preload("res://fx/layers/core.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const FLIPS := preload("res://fx/fx_flipbook_batch.gd")
const SFX := preload("res://audio/sfx.gd")
const WEAPON_MIX := preload("res://audio/weapon_mix.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const MANIFEST := "res://render/test/shader_bank_manifest.txt"
const FACTIONS := ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]
const DYNAMIC_AUDIO_SETS := [
	"ambient",
	"evt_pass_by_slug",
	"acid_sizzle_j1",
	"shield_sputter_j1",
	"weapon_body_organic_waveh",
	"weapon_body_crystal_waveh",
	"weapon_body_obsidian_waveh",
]


class ErrorLog extends Logger:
	var rows: Array[String] = []
	var lock := Mutex.new()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String,
			_notify: bool, type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if type == Logger.ERROR_TYPE_WARNING:
			return
		lock.lock()
		rows.append(rationale if not rationale.is_empty() else code)
		lock.unlock()


var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "fx_polish_4211_check", 90.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	checks += 1
	print(("ok: " if ok else "FAIL: ") + msg)
	if not ok:
		failures += 1


func _check_smoke_light_hoisting(errors: ErrorLog) -> void:
	var sl: String = SH.SMOKE_LIGHT
	_check(sl.contains("varying flat vec3 smoke_sun;") and sl.contains("varying flat vec4 smoke_lights[4];")
		and sl.contains("if (f <= 0.0) { return vec4(0.0); }"),
		"SMOKE_LIGHT declares flat varyings and early-outs out-of-range lights in vertex()")
	var frag_body := sl.get_slice("vec3 smoke_light(", 1)
	_check(not frag_body.contains("VIEW_MATRIX") and not frag_body.contains("length(to_l)")
		and not frag_body.contains("normalize(") and frag_body.contains("smoke_lights[i]"),
		"smoke_light() fragment helper performs zero per-pixel view transforms or distance divides")

	# Verify vertex hoisting via VERTEX_PROBE across in-range, out-of-range, contact, disabled and zero-gain cases.
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = SH.DEATH_FLIPBOOK
	var sun_dir := Vector3(-0.6, 0.7, 0.35).normalized()
	mat.set_shader_parameter("smoke_sun_dir", sun_dir)
	mat.set_shader_parameter("smoke_lpos", PackedVector4Array([
		Vector4(2.0, 0.0, 0.0, 4.0),   # in range: f = 0.5, f^2 = 0.25
		Vector4(9.0, 0.0, 0.0, 4.0),   # out of range: early-out to zero
		Vector4(0.0, 0.0, 0.0, 3.0),   # colocated hit: dir zero, f^2 = 1.0
		Vector4(0.0, 0.0, 0.0, 0.0),   # disabled
	]))
	var rot := Basis.from_euler(Vector3(0.35, -0.8, 0.2))
	var view := Projection(Transform3D(rot, Vector3.ZERO))
	var inputs := {
		"MODEL_MATRIX": Projection.IDENTITY,
		"VIEW_MATRIX": view,
		"PROJECTION_MATRIX": Projection.IDENTITY,
		"VERTEX": Vector3.ZERO,
	}
	var globals := {"scene_t": 0.0, "fx_px": 1.0}
	var probe := VERTEX_PROBE.new(mat, globals)
	var res := probe.run(inputs)
	var got_sun: Vector3 = res.get("smoke_sun", Vector3.ZERO)
	var want_sun: Vector3 = (rot * sun_dir).normalized()
	var got_lights: PackedVector4Array = res.get("smoke_lights", PackedVector4Array())
	var dir0: Vector3 = (rot * Vector3(2.0, 0.0, 0.0)).normalized()
	var lights_ok := probe.trouble.is_empty() and got_sun.is_equal_approx(want_sun) and got_lights.size() == 4 \
		and Vector3(got_lights[0].x, got_lights[0].y, got_lights[0].z).is_equal_approx(dir0) \
		and is_equal_approx(got_lights[0].w, 0.25) \
		and got_lights[1] == Vector4.ZERO \
		and got_lights[2] == Vector4(0.0, 0.0, 0.0, 1.0) \
		and got_lights[3] == Vector4.ZERO
	_check(lights_ok, "VERTEX_PROBE confirms hoisted smoke_sun and smoke_lights[4] under rotated VIEW_MATRIX")

	# Visual parity: feed live VERTEX_PROBE hoisted outputs into smoke_light() fragment math and compare to unhoisted reference.
	var sun_col := Vector3(0.95, 0.82, 0.68)
	var amb_col := Vector3(0.14, 0.12, 0.20)
	var lpos_arr := PackedVector4Array([
		Vector4(1.5, -0.5, 0.8, 5.0), Vector4(12.0, 0.0, 0.0, 3.0), Vector4(0.0, 0.0, 0.0, 2.0), Vector4.ZERO])
	var lcol := [Vector3(2.4, 1.1, 0.3), Vector3(4.0, 0.2, 0.2), Vector3(0.6, 1.8, 2.5), Vector3.ONE]
	var parity_ok := true
	for gain: float in [0.0, 0.5, 1.0]:
		mat.set_shader_parameter("smoke_lpos", lpos_arr)
		mat.set_shader_parameter("smoke_dyn_gain", gain)
		var gprobe := VERTEX_PROBE.new(mat, globals)
		var gres := gprobe.run(inputs)
		var probed_sun: Vector3 = gres.get("smoke_sun", Vector3.ZERO)
		var probed_lights: PackedVector4Array = gres.get("smoke_lights", PackedVector4Array())
		if not gprobe.trouble.is_empty() or probed_lights.size() != 4:
			parity_ok = false
			continue
		for n: Vector3 in [Vector3(0.0, 0.0, 1.0), Vector3(0.6, -0.5, 0.62).normalized(), Vector3(-0.7, 0.4, 0.59).normalized()]:
			for thin: float in [0.0, 0.45, 1.0]:
				var ref_back: float = clampf(-want_sun.z, 0.0, 1.0)
				var ref_base: Vector3 = sun_col * 0.8 + amb_col * 1.43 + sun_col * ref_back * thin * thin * 0.55
				var hoist_back: float = clampf(-probed_sun.z, 0.0, 1.0)
				var hoist_base: Vector3 = sun_col * 0.8 + amb_col * 1.43 + sun_col * hoist_back * thin * thin * 0.55
				var ref_dyn := Vector3.ZERO
				var hoist_dyn := Vector3.ZERO
				if gain > 0.01:
					for i in 4:
						var lp: Vector4 = lpos_arr[i]
						var lc: Vector3 = lcol[i]
						if lp.w > 0.001:
							var to_l := Vector3(lp.x, lp.y, lp.z)
							var f: float = clampf(1.0 - to_l.length() / lp.w, 0.0, 1.0)
							var lv: Vector3 = rot * to_l
							var lv_len: float = lv.length()
							var ref_wrap: float = clampf((n.dot(lv / lv_len) + 0.5) / 1.5, 0.0, 1.0) if lv_len > 0.0001 else 1.0
							ref_dyn += lc * (f * f) * (ref_wrap + 0.6 * thin)
						var packed: Vector4 = probed_lights[i]
						if packed.w > 0.0:
							var pdir := Vector3(packed.x, packed.y, packed.z)
							var h_wrap: float = 1.0 if pdir == Vector3.ZERO else clampf((n.dot(pdir) + 0.5) / 1.5, 0.0, 1.0)
							hoist_dyn += lc * packed.w * (h_wrap + 0.6 * thin)
				ref_dyn *= gain
				hoist_dyn *= gain
				var ref_rgb: Vector3 = ref_base + Vector3(ref_dyn.x / (1.0 + ref_dyn.x), ref_dyn.y / (1.0 + ref_dyn.y), ref_dyn.z / (1.0 + ref_dyn.z)) * 0.9
				var hoist_rgb: Vector3 = hoist_base + Vector3(hoist_dyn.x / (1.0 + hoist_dyn.x), hoist_dyn.y / (1.0 + hoist_dyn.y), hoist_dyn.z / (1.0 + hoist_dyn.z)) * 0.9
				if ref_rgb.distance_to(hoist_rgb) > 0.00001:
					parity_ok = false
	_check(parity_ok, "live VERTEX_PROBE hoisted SMOKE_LIGHT shading matches per-pixel reference across gains, normals, and thicknesses")

	# All 6 smoke shaders compile cleanly with zero errors and match the live production shader bank + manifest.
	var fx := FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "shake": 0.0, "seed": 4347})
	var weapon_code := WEAP._weapon_shader_code(fx)
	var batch_code := FLIPS.batched_code(weapon_code, false)
	var combat_batch := FLIPS.CombatBatch.batched_code(COMBAT.SHADER_VOLUMETRIC, "mix", false)
	var smoke_codes := [SH.DEATH_FLIPBOOK, COMBAT.SHADER_VOLUMETRIC, CORE.CORE_FLIPBOOK, weapon_code, batch_code, combat_batch]
	var before := errors.rows.size()
	for code: String in smoke_codes:
		var sh := Shader.new()
		sh.code = code
		var uniforms := sh.get_shader_uniform_list()
		_check(not uniforms.is_empty(), "smoke shader compiles with uniforms (%d)" % uniforms.size())
	_check(errors.rows.size() == before, "all 6 SMOKE_LIGHT shaders compile with zero errors")
	var manifest_labels: Array[String] = []
	for line in FileAccess.get_file_as_string(MANIFEST).split("\n"):
		var s := line.strip_edges()
		if not s.is_empty() and not s.begins_with("#"):
			manifest_labels.append(s)
	manifest_labels.sort()
	var bank: Dictionary = BUILD_ASSETS.collect_production_shaders()
	var live_labels: Array[String] = []
	for tag in bank.values():
		live_labels.append(str(tag))
	live_labels.sort()
	_check(not manifest_labels.is_empty() and live_labels == manifest_labels,
		"live collect_production_shaders() labels match reviewed shader_bank_manifest.txt (%d labels)" % live_labels.size())
	var smoke_in_bank := smoke_codes.all(func(c: String) -> bool: return bank.has(c))
	_check(smoke_in_bank and bank.has(SH.ship_trail_code(SHIP.TRAIL_PTS)),
		"all 6 SMOKE_LIGHT shaders and ship_trail_code resolve inside the live production shader bank")
	fx.release(false)
	fx.free()


func _check_trail_plume_fields(errors: ErrorLog) -> void:
	var before := errors.rows.size()
	var trail_code := SH.ship_trail_code(SHIP.TRAIL_PTS)
	var sh := Shader.new()
	sh.code = trail_code
	var u_names := sh.get_shader_uniform_list().map(func(u: Dictionary) -> String: return String(u["name"]))
	_check(errors.rows.size() == before and u_names.has("plume_fields") and u_names.has("use_strip_taper")
		and trail_code.contains("texture(plume_fields,"),
		"SH.ship_trail_code compiles cleanly and samples uniform sampler2D plume_fields")

	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0, "seed": 4347})

	for fac in FACTIONS:
		var body := Node3D.new()
		world.add_child(body)
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(14.0, 2.5, 4.5)
		mi.mesh = box
		body.add_child(mi)
		fx.add_ship("trail_" + fac, body, {"meshes": [mi], "shielded": false, "faction": fac})
		var s = fx.ships["trail_" + fac]
		_check(not s._trails.is_empty(), "%s builds moving-ship TRAIL instances" % fac)
		var tmat: ShaderMaterial = s._trails[0]["mi"].material_override
		var tex: Variant = tmat.get_shader_parameter("plume_fields")
		_check(tex is Texture2D and tex == s._eng_rib_mat.get_shader_parameter("plume_fields")
			and is_equal_approx(float(tmat.get_shader_parameter("use_strip_taper")), 1.0),
			"%s moving-ship TRAIL binds exact faction plume_fields Texture2D with strip taper" % fac)
		# Move ship and advance FX to verify trail strip updates with zero shader/runtime errors.
		fx.set_engine("trail_" + fac, 1.5)
		for step_i in 6:
			body.position += Vector3(1.2, 0.0, 0.0)
			fx.step(1.0 / 60.0)
		_check(s._trails[0]["hist"].size() >= 2, "%s moving-ship TRAIL records live motion history" % fac)
		# Verify null _eng_rib_mat fallback in _build_trails still binds faction plume_fields cleanly for every faction.
		for t in s._trails:
			(t["mi"] as Node).queue_free()
		s._trails.clear()
		var saved_rib = s._eng_rib_mat
		s._eng_rib_mat = null
		s._build_trails(fx)
		var fb_mat: ShaderMaterial = s._trails[0]["mi"].material_override
		var fb_tex: Variant = fb_mat.get_shader_parameter("plume_fields")
		_check(fb_tex is Texture2D and fb_tex == saved_rib.get_shader_parameter("plume_fields"),
			"%s _build_trails fallback binds faction plume_fields cleanly when _eng_rib_mat is null" % fac)
		s._eng_rib_mat = saved_rib
		fx.remove_ship("trail_" + fac)
		body.free()

	_check(errors.rows.size() == before, "all 6 faction TRAIL plume_fields tests ran with zero errors")
	fx.release(false)
	fx.free()
	world.free()


func _check_authored_fx_allow_hygiene() -> void:
	var allow_path := ProjectSettings.globalize_path("res://..").path_join("contrib/opus/tools/authored_fx_allow.json").simplify_path()
	if not FileAccess.file_exists(allow_path):
		allow_path = ProjectSettings.globalize_path("res://").path_join("../contrib/opus/tools/authored_fx_allow.json").simplify_path()
	if not FileAccess.file_exists(allow_path):
		# Pack/scratch environments without contrib/ print a skip without inflating the pass count.
		print("skip: authored_fx_allow.json not present outside full repo checkout")
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(allow_path))
	_check(parsed is Array and not (parsed as Array).is_empty(), "authored_fx_allow.json parses as a non-empty Array")
	if not (parsed is Array):
		return
	var entries: Array = parsed
	var stale_found := []
	var ship_eng_ok := false
	var fx_warm_ok := false
	var hollow_ast_ok := false
	var world_deb_ok := false
	for e in entries:
		if not (e is Dictionary):
			continue
		var f := str(e.get("file", ""))
		var fn := str(e.get("function", ""))
		var sh := str(e.get("shader", ""))
		var shapes: Dictionary = e.get("shapes", {})
		if sh == "DEATH_PARTICLES" or f.ends_with("render_synth.js") or f == "godot/audio/cues.json" \
				or (f == "godot/fx/fx_death.gd" and (sh == "SLAG" or fn == "_slag_material")) \
				or (f == "godot/ui/campaign/map3d_system.gd" and fn in ["hollow_sun", "wreck_scraps"]) \
				or (f == "godot/ui/campaign/map3d.gd" and fn == "_dead_hull"):
			stale_found.append("%s:%s%s" % [f, fn, sh])
		if f == "godot/fx/fx_ship.gd" and fn == "_build_engines":
			ship_eng_ok = int(shapes.get("fx.mat (SPRITE)", -1)) == 1 and int(shapes.get("fx.mat (RIBBON)", -1)) == 1
		elif f == "godot/fx/fx.gd" and fn == "warmup":
			fx_warm_ok = int(shapes.get("ArrayMesh", -1)) == 1
		elif f == "godot/ui/campaign/map3d_props.gd" and fn == "hollow_asteroid":
			hollow_ast_ok = not shapes.has("TorusMesh") and int(shapes.get("ShaderMaterial", -1)) == 1
		elif f == "godot/world/world_living.gd" and fn == "_debris":
			world_deb_ok = int(shapes.get("ShaderMaterial", -1)) == 2
	_check(stale_found.is_empty(), "authored_fx_allow.json contains zero pruned stale entries (%s)" % str(stale_found))
	_check(ship_eng_ok and fx_warm_ok and hollow_ast_ok and world_deb_ok,
		"authored_fx_allow.json holds narrowed per-kind counts (ship_eng=%s fx_warm=%s ast=%s deb=%s)"
		% [ship_eng_ok, fx_warm_ok, hollow_ast_ok, world_deb_ok])


func _collect_cue_sets(node: Variant, out_sets: Dictionary, non_empty_synth: Array, path_prefix: String) -> void:
	if node is Dictionary:
		var d := node as Dictionary
		if d.has("s") and d["s"] is String and not String(d["s"]).is_empty():
			out_sets[String(d["s"])] = true
		for k in d:
			var ks := str(k)
			var val = d[k]
			if (ks == "synth" or ks == "synth_takes") and val is Array and not (val as Array).is_empty():
				non_empty_synth.append(path_prefix + "." + ks)
			else:
				_collect_cue_sets(val, out_sets, non_empty_synth, path_prefix + "." + ks if not path_prefix.is_empty() else ks)
	elif node is Array:
		for item in node:
			_collect_cue_sets(item, out_sets, non_empty_synth, path_prefix)


func _check_audio_clip_hygiene(errors: ErrorLog) -> void:
	var idx_raw := FileAccess.get_file_as_string("res://audio/clips/index.json")
	var cues_raw := FileAccess.get_file_as_string("res://audio/cues.json")
	var index = JSON.parse_string(idx_raw)
	var cues = JSON.parse_string(cues_raw)
	_check(index is Dictionary and not (index as Dictionary).is_empty(),
		"audio/clips/index.json parses as a non-empty Dictionary")
	_check(cues is Dictionary and not (cues as Dictionary).is_empty(),
		"audio/cues.json parses as a non-empty Dictionary")
	if not (index is Dictionary) or not (cues is Dictionary):
		return

	var cue_sets := {}
	var non_empty_synth := []
	_collect_cue_sets(cues, cue_sets, non_empty_synth, "")
	_check(non_empty_synth.is_empty(), "audio/cues.json has zero non-empty synth arrays (%s)" % str(non_empty_synth))

	var missing_in_index := []
	for s_key in cue_sets:
		if not (index as Dictionary).has(s_key):
			missing_in_index.append(s_key)
	_check(missing_in_index.is_empty(),
		"100%% of cues.json clip set references exist in clips/index.json (%d sets, missing=%s)"
		% [cue_sets.size(), str(missing_in_index)])

	var known_dynamic := {}
	for dk in DYNAMIC_AUDIO_SETS:
		known_dynamic[dk] = true
	for bk in WEAPON_MIX.BODY_BY_FACTION.values():
		known_dynamic[str(bk)] = true
	known_dynamic[WEAPON_MIX.BODY_SET] = true

	var unreferenced := []
	var empty_sets := []
	var missing_disk := []
	var indexed_files := {}
	for key in (index as Dictionary):
		var takes = (index as Dictionary)[key]
		if not (takes is Array) or (takes as Array).is_empty():
			empty_sets.append(str(key))
			continue
		if not cue_sets.has(key) and not known_dynamic.has(key):
			unreferenced.append(str(key))
		for fn in takes:
			var fstr := str(fn)
			indexed_files[fstr] = true
			if not FileAccess.file_exists("res://audio/clips/" + fstr):
				missing_disk.append(fstr)
	_check(empty_sets.is_empty(), "every index.json clip set has >= 1 take (%s)" % str(empty_sets))
	_check(unreferenced.is_empty(),
		"zero unreferenced clip sets remain in audio/clips/index.json (%d sets audited, orphan=%s)"
		% [(index as Dictionary).size(), str(unreferenced)])
	_check(missing_disk.is_empty(),
		"100%% of %d indexed clip files exist under res://audio/clips/ (missing=%s)"
		% [indexed_files.size(), str(missing_disk)])

	var dir := DirAccess.open("res://audio/clips")
	var unindexed_disk := []
	if dir != null:
		for fname in dir.get_files():
			if (fname.ends_with(".ogg") or fname.ends_with(".wav")) and not indexed_files.has(fname):
				unindexed_disk.append(fname)
	_check(unindexed_disk.is_empty(),
		"zero unindexed orphan audio files remain in res://audio/clips/ (%s)" % str(unindexed_disk))

	# Headless Sfx bootstrap confirms all clips load cleanly with zero errors.
	var before := errors.rows.size()
	var sfx := SFX.new()
	root.add_child(sfx)
	await process_frame
	var loaded_ok := sfx.clips.size() == (index as Dictionary).size()
	for k in (index as Dictionary):
		var takes: Array = sfx.clips.get(k, [])
		if takes.size() != ((index as Dictionary)[k] as Array).size():
			loaded_ok = false
			break
	sfx.stop_all()
	sfx.free()
	_check(loaded_ok and errors.rows.size() == before,
		"Sfx loads all %d clip sets and takes cleanly headless with zero errors" % (index as Dictionary).size())


func _run() -> void:
	var errors := ErrorLog.new()
	OS.add_logger(errors)
	_check_smoke_light_hoisting(errors)
	_check_trail_plume_fields(errors)
	_check_authored_fx_allow_hygiene()
	await _check_audio_clip_hygiene(errors)
	OS.remove_logger(errors)
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	print("FX_POLISH_4211_CHECK %s: %d checks, %d failures" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(1 if failures > 0 else 0)
