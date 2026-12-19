extends SceneTree
# Issue 3129: verifies sculpted volumetric nebula (Direction N2) and braided plasma ion storm (Direction S2):
#   - All five authored 1024x1024 PNGs load losslessly with mipmaps. Only the isolated dust card fades to zero.
#   - Every updated nebula, storm, filament, mote, corona and fallback shader compiles with zero shader errors.
#   - Nebula N2: Max multi-strata card counts (5/hex + veil + hero dust cores), live Hollow Sun / planet sun_v + sun_col
#     plumbed into GAS_SHADER, FOG_SHADER and LookFogKey, Henyey-Greenstein + 3-step Beer-Lambert + powder self-shadowing,
#     dark absorption dust cores + hydrogen rose (RULEBOOK 10.9, zero indigo/purple), zero full-screen fog density floor,
#     tighter GAS_FEATHER_END, preserved WAKE_SHIFT/WAKE_THIN markers and VS_GAS_WISPS / R82b crisp-hull contract.
#   - Ion Storm S2: zero vertical bolt_a/b/c clipart cards by default, batched curved 3D horizontal/oblique IonFilaments
#     MultiMesh inside y = -1..+11 backed by ion_arc_braids.png, Max storm cards raised to 4/hex + veil, live sun rim
#     plumbed into ION.CARDS and ION.FOG, saturated electric-cyan LS_BOLT_CORE (no flat white clip), IonMotes MultiMesh,
#     smooth 0.45-0.75 s travelling filament cascades under WCAG < 3 flashes/s, and decoupled storm_drained hull corona
#     that activates cleanly, respects Reduced Flashing and R82b crisp hulls, and expires with zero leaks.

const GUARD := preload("res://tools/ci/check_guard.gd")
const WORLD := preload("res://world/world.gd")
const LIVING := preload("res://world/world_living.gd")
const ION := preload("res://world/ion_storm.gd")
const GAS_CAPTURE := preload("res://world/gas_2035_capture.gd")
const LOOK := preload("res://render/look.gd")
const LS := preload("res://render/line_style.gd")
const BL := preload("res://world/board_look.gd")
const WS := preload("res://world/world_shaders.gd")
const WAKE := preload("res://world/nebula_wake.gd")
const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")

const MAP_SIZE := 1024
const STEP := 1.0 / 60.0
const SEED := 4129

class _ShaderErrorLogger extends Logger:
	var count := 0
	var lines: Array[String] = []
	func _log_error(_fn: String, _file: String, _line: int, code: String, why: String, _notify: bool,
			kind: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_SHADER or (code + why).contains("Shader compilation failed"):
			count += 1
			lines.append(code + " " + why)

var failures := 0
var _shader_log := _ShaderErrorLogger.new()


func _init() -> void:
	GUARD.arm(self, "nebula_storm_3129_check", 120.0)
	OS.set_environment("VS_WORLD_PREVIEW", "1")
	OS.unset_environment("VS_STORM_BOLTS")
	OS.unset_environment("VS_NEBULA_ROUTE")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if ok:
		print("  ok: ", msg)
	else:
		failures += 1
		printerr("  FAIL: ", msg)


func _compiles(label: String, code: String) -> void:
	var before := _shader_log.count
	var sh := Shader.new()
	sh.code = code
	sh.get_shader_uniform_list()
	_check(_shader_log.count == before, "%s shader compiles cleanly" % label)


func _import_param(path: String, key: String) -> String:
	var f := FileAccess.open(path + ".import", FileAccess.READ)
	if f == null:
		return ""
	for line in f.get_as_text().split("\n"):
		if line.begins_with(key + "="):
			return line.substr(key.length() + 1).strip_edges()
	return ""


func _check_storm_dust(img: Image) -> void:
	# The brightest possible idle card is the baked sRGB colour under a white sun at normal incidence.
	# Alpha mixing several such cards cannot exceed that peak over a dark backdrop.
	_check(ION.CARDS.contains("flow_tex : source_color, filter_linear_mipmap, repeat_disable")
		and ION.CARDS.contains("dust.rgb * (0.82 + 0.34 * rim") and ION.CARDS.contains("blend_mix"),
		"S2: the isolated dust card uses linear light, bounded sun gain and alpha blending")
	var half_size := img.get_width() * 0.5
	var border := 0.0
	var peak := 0.0
	var core := 0.0
	var opacity := 0.0
	var rim := 0.0
	var core_count := 0
	var rim_count := 0
	for y in img.get_height():
		for x in img.get_width():
			var pixel := img.get_pixel(x, y)
			var radius := Vector2(x + 0.5, y + 0.5).distance_to(Vector2(half_size, half_size)) / half_size
			if radius >= 0.98:
				border = maxf(border, pixel.a)
			var luminance := pixel.srgb_to_linear().get_luminance() * 1.16
			peak = maxf(peak, luminance)
			if radius < 0.20:
				core += luminance
				opacity += pixel.a
				core_count += 1
			elif radius > 0.45 and radius < 0.70:
				rim += luminance * pixel.a
				rim_count += 1
	core /= core_count
	opacity /= core_count
	rim /= rim_count
	_check(border == 0.0, "S2: entire outer dust border is transparent (max alpha %.4f)" % border)
	_check(peak < 0.16 and core < 0.009 and opacity > 0.75,
		"S2: idle card has a dark absorbing core (peak %.4f, core %.4f, opacity %.3f)" % [peak, core, opacity])
	_check(rim > 2.0 * core and rim > 0.010,
		"S2: fine ionized rim remains distinct from the dark core (rim %.4f)" % rim)


func _check_authored_textures() -> void:
	var paths := [
		LIVING.NEBULA_BILLOW_A_PATH,
		LIVING.NEBULA_BILLOW_B_PATH,
		LIVING.NEBULA_BILLOW_C_PATH,
		LIVING.ION_FILAMENT_FLOW_PATH,
		LIVING.ION_ARC_PATH,
	]
	for p in paths:
		_check(FileAccess.file_exists(p), "authored map exists on disk: %s" % p)
		_check(FileAccess.file_exists(p + ".import"), "import sidecar exists: %s.import" % p)
		_check(_import_param(p, "compress/mode") == "0", "%s imports lossless (compress/mode=0)" % p.get_file())
		_check(_import_param(p, "mipmaps/generate") == "true", "%s generates mipmaps" % p.get_file())
		_check(_import_param(p, "process/fix_alpha_border") == "false", "%s preserves linear alpha data (fix_alpha_border=false)" % p.get_file())
		var png := FileAccess.open(p, FileAccess.READ)
		_check(png != null and png.get_length() < 2000000, "%s stays below 2 MB" % p.get_file())
		var tex := load(p) as Texture2D
		_check(tex != null and tex.get_width() == MAP_SIZE and tex.get_height() == MAP_SIZE, "%s loads as 1024x1024 Texture2D" % p.get_file())
		if tex == null:
			continue
		var img := tex.get_image()
		if img.is_compressed():
			img.decompress()
		if p == LIVING.ION_FILAMENT_FLOW_PATH:
			_check_storm_dust(img)
			continue
		var min_a := 1.0
		var max_a := 0.0
		var max_r := 0.0
		var seam_lr := 0.0
		var seam_tb := 0.0
		for y in range(0, MAP_SIZE, 4):
			var c_l := img.get_pixel(0, y)
			var c_r := img.get_pixel(MAP_SIZE - 1, y)
			seam_lr += absf(c_l.r - c_r.r) + absf(c_l.g - c_r.g) + absf(c_l.b - c_r.b) + absf(c_l.a - c_r.a)
			for x in range(0, MAP_SIZE, 8):
				var c := img.get_pixel(x, y)
				min_a = minf(min_a, c.a)
				max_a = maxf(max_a, c.a)
				max_r = maxf(max_r, c.r)
		for x in range(0, MAP_SIZE, 4):
			var c_t := img.get_pixel(x, 0)
			var c_b := img.get_pixel(x, MAP_SIZE - 1)
			seam_tb += absf(c_t.r - c_b.r) + absf(c_t.g - c_b.g) + absf(c_t.b - c_b.b) + absf(c_t.a - c_b.a)
		seam_lr /= MAP_SIZE
		seam_tb /= MAP_SIZE
		_check(max_a > 0.75 and min_a < 0.15 and max_r > 0.65,
			"%s has full sculptural dynamic range (A=%.2f..%.2f Rmax=%.2f)" % [p.get_file(), min_a, max_a, max_r])
		_check(seam_lr < 0.08 and seam_tb < 0.08,
			"%s tiles seamlessly (seam LR=%.4f TB=%.4f)" % [p.get_file(), seam_lr, seam_tb])


func _split_call_args(text: String, open_paren: int) -> Array[String]:
	var args: Array[String] = []
	var depth := 0
	var start := open_paren + 1
	for i in range(open_paren + 1, text.length()):
		var ch := text.substr(i, 1)
		if ch == "(":
			depth += 1
		elif ch == ")":
			if depth == 0:
				args.append(text.substr(start, i - start).strip_edges())
				return args
			depth -= 1
		elif ch == "," and depth == 0:
			args.append(text.substr(start, i - start).strip_edges())
			start = i + 1
	return args


func _check_smoothstep_edges(label: String, code: String) -> void:
	var bad: Array[String] = []
	var num_rx := RegEx.new()
	num_rx.compile("^[+-]?(?:\\d+\\.\\d*|\\.?\\d+)$")
	var scale_rx := RegEx.new()
	scale_rx.compile("^([A-Za-z_][A-Za-z0-9_]*)\\s*\\*\\s*([0-9.]+)$")
	var pos := 0
	var call_count := 0
	while true:
		var idx := code.find("smoothstep(", pos)
		if idx < 0:
			break
		pos = idx + 11
		var args := _split_call_args(code, idx + 10)
		if args.size() < 3:
			bad.append("malformed smoothstep at %d" % idx)
			continue
		call_count += 1
		var e0 := args[0]
		var e1 := args[1]
		if e0 == e1:
			bad.append("equal edges smoothstep(%s, %s, ...)" % [e0, e1])
		elif num_rx.search(e0) != null and num_rx.search(e1) != null:
			if float(e0) >= float(e1):
				bad.append("reversed numeric smoothstep(%s, %s, ...)" % [e0, e1])
		else:
			var m1 := scale_rx.search(e1)
			if m1 != null and m1.get_string(1) == e0 and float(m1.get_string(2)) <= 1.0:
				bad.append("reversed scaled smoothstep(%s, %s, ...)" % [e0, e1])
	_check(bad.is_empty(), "%s: all %d smoothstep() edges strictly ascending (%s)" % [label, call_count, ", ".join(bad)])


func _check_shaders_and_palette() -> void:
	var shader_suite := {
		"GAS_SHADER (high lattice)": LIVING._gas_card_shader(false, true, true),
		"GAS_SHADER (wake injected)": WAKE.into_cards(LIVING._gas_card_shader(false, true, true), WAKE.HIGH_POINTS),
		"FOG_SHADER (nebula)": LIVING._fog_shader(false),
		"FOG_SHADER (wake injected)": WAKE.into_fog(LIVING._fog_shader(false), WAKE.HIGH_POINTS),
		"ION.CARDS": LIVING._gas_card_shader(true, true, true),
		"ION.FOG": LIVING._fog_shader(true),
		"ION.FILAMENT": ION.FILAMENT,
		"ION.MOTES": ION.MOTES,
		"ION.CORONA": ION.CORONA,
		"LIVING.BOLT_SHADER": LIVING.BOLT_SHADER,
		"LIVING.BOLT_FLIP_SHADER": LIVING.BOLT_FLIP_SHADER,
		"LIVING.DUST_SHADER": LIVING.DUST_SHADER,
	}
	for label in shader_suite:
		var code: String = shader_suite[label]
		_compiles(label, code)
		_check_smoothstep_edges(label, code)
	for src_path in ["res://world/ion_storm.gd", "res://world/world_living.gd"]:
		_check_smoothstep_edges(src_path.get_file() + " source", FileAccess.get_file_as_string(src_path))
	_compiles("WORLD.CLOUD_SHADER", WORLD.CLOUD_SHADER.replace("%NOISE%", WS.NOISE))
	_check(not ION.CARDS.contains(", 2.0)") and not ION.FILAMENT.contains(", 2.0)")
		and not ION.MOTES.contains(", 2.0)") and not ION.CORONA.contains(", 2.0)"),
		"S2: ion_storm.gd shaders avoid pow(..., 2.0) in favor of explicit multiplication")

	# N2 contracts: HG phase, 3-step Beer-Lambert + powder, dark dust cores, rose palette, wake markers, R82b wisps
	_check(LIVING.GAS_SHADER.contains("hg_phase(") and LIVING.GAS_SHADER.contains("tau_sun")
		and LIVING.GAS_SHADER.contains("exp(-tau_sun") and LIVING.GAS_SHADER.contains("powder"),
		"N2: GAS_SHADER runs dual-lobe Henyey-Greenstein phase and 3-step Beer-Lambert + powder self-shadowing")
	_check(LIVING.GAS_SHADER.contains("c_dust") and LIVING.GAS_SHADER.contains("dust_pocket")
		and LIVING.GAS_SHADER.contains("billow_a") and LIVING.GAS_SHADER.contains("billow_b") and LIVING.GAS_SHADER.contains("billow_c"),
		"N2: GAS_SHADER samples all three authored billow maps and separates dark dust cores")
	var uv := LIVING.GAS_SHADER.get_slice("vec2 buv = ", 1).get_slice(";", 0)
	_check(uv.contains("vQ") and uv.contains("gas_time") and not uv.contains(".xz")
		and LIVING.GAS_SHADER.contains("gas_card_sun(vI.y,") and LIVING.GAS_SHADER.contains("dot(b_norm, card_sun)"),
		"N2: drifting relief and the sun use the rotated card plane at every camera angle")
	_check(LIVING.GAS_SHADER.count("// WAKE_SHIFT") == 1 and LIVING.GAS_SHADER.count("// WAKE_THIN") == 1
		and LIVING.FOG_SHADER.count("// WAKE_SHIFT") == 1 and LIVING.FOG_SHADER.count("// WAKE_THIN") == 1,
		"N2: WAKE_SHIFT and WAKE_THIN markers stay intact in card and fog shaders")
	_check(LIVING.NEBULA_LIT.x > LIVING.NEBULA_LIT.z * 2.0 and LIVING.NEBULA_LIT.z > LIVING.NEBULA_LIT.y
		and LIVING.NEBULA_DUST.x > LIVING.NEBULA_DUST.y,
		"N2: RULEBOOK 10.9 hydrogen-rose nebula and rose-charcoal dust cores (zero indigo-purple)")
	_check(not WORLD.CLOUD_SHADER.contains("0.43, 0.20, 0.80"),
		"N2: legacy world.gd CLOUD_SHADER no longer carries violet-blue fallback")
	_check(is_equal_approx(LIVING.GAS_FEATHER_END, 1.35),
		"N2: GAS_FEATHER_END tightened to 1.35 for cleaner cover hex footprints")

	# S2 palette: LS_BOLT_CORE tuned down from 2.2 flat white clip to saturated electric ice-cyan
	var core: Color = LS.col("bolt_core")
	var skirt: Color = LS.col("bolt_skirt")
	_check(core.b <= 1.6 and core.b > core.g and core.g > core.r and core.r < 1.0,
		"S2: LS_BOLT_CORE is saturated electric ice-cyan without flat-white AgX clip (%s)" % str(core))
	_check(skirt.b > skirt.g and skirt.g > skirt.r,
		"S2: LS_BOLT_SKIRT is deep saturated electric cyan-sapphire (%s)" % str(skirt))
	_check(ION.CARDS.contains("uniform vec3 sun_v") and ION.CARDS.contains("uniform vec3 sun_col")
		and not ION.CARDS.contains("vec3(0.24, 0.38, 0.28)"),
		"S2: ION.CARDS uses live sun_v and sun_col instead of hardcoded static sun")
	_check(ION.FILAMENT.contains("LS_BOLT_CORE") and ION.FILAMENT.contains("LS_BOLT_SKIRT")
		and ION.FILAMENT.contains("flow_tex") and ION.FILAMENT.contains("depth_tex"),
		"S2: ION.FILAMENT uses shared line_style colors, authored flow_tex, and R82b depth guard")
	_check(ION.FILAMENT.contains("bool over_hull = depth > 0.000001 && opaque.y > -20.0;")
		and ION.FILAMENT.contains("if (over_hull && hull_wisp_cap <= 0.0) { discard; }")
		and ION.FILAMENT.contains("ALPHA = over_hull ? min(alpha, hull_wisp_cap) : alpha;"),
		"S2: opaque hulls reject filaments or cap their final alpha at hull_wisp_cap")
	_check(LIVING.FILAMENT_SUBDIV >= 63 and LIVING.CORONA_SUBDIV >= 31 and ION.FILAMENT.contains("arc_fade(vArc)")
		and ION.CORONA.contains("arc_fade(vArc)") and ION.ARC_SHAPE.contains("tips * tips * edges * edges"),
		"S2: both cubic strips taper at both ends and fade across their width")
	_check(ION.MOTES.contains("dot(vQ, vQ)") and not ION.MOTES.contains("stretch"),
		"S2: ion dust uses round kernels without speed streaks")
	_check(ION.MOTES.contains("vertical_fade = smoothstep(-2.5, -1.5, pos.y) * (1.0 - smoothstep(11.0, 12.0, pos.y));")
		and ION.MOTES.contains("vAlpha = smoothstep(0.0, 2.2, edge) * vertical_fade *"),
		"S2: mote alpha fades to zero at both vertical wrap boundaries (-2.5 and 12.0)")


func _check_landmark_and_fog_alignment() -> void:
	var parent := Node3D.new()
	root.add_child(parent)
	var env := Environment.new()
	var key := DirectionalLight3D.new()
	var fill := DirectionalLight3D.new()
	parent.add_child(key)
	parent.add_child(fill)
	LOOK.apply(env, key, fill, {"quality": "max"})
	LIVING.apply_fog(parent, env, 170.0, "max", true)
	_check(env.volumetric_fog_enabled and is_equal_approx(env.volumetric_fog_density, 0.0),
		"N2: volumetric fog ambient floor is strictly 0.0 (RULEBOOK 10.4 zero full-screen fog)")
	# Reuse the LookFogKey created by LIVING.apply_fog (or create one if running on a non-Forward+ renderer).
	var fog_key := parent.get_node_or_null("LookFogKey") as DirectionalLight3D
	if fog_key == null:
		fog_key = DirectionalLight3D.new()
		fog_key.name = "LookFogKey"
		parent.add_child(fog_key)

	var hw := func(q: int, r: int) -> Vector3:
		return Vector3(q * 17.320508 + r * 8.660254, 0.0, r * 15.0)
	var api := API.new()
	_check(api.load_rules() == "", "rules load for deadstar landmark check")
	api.new_battle_scenario({"seed": SEED, "sector": 2, "admiral": "vex", "fleet": ["warden"], "fac": "sunward",
		"kind": "fight", "obj": "rout", "shape": "deadstar", "map": "open", "dep": "line"}, SEED)
	var terrain: Dictionary = api.R.B["terrain"]
	terrain.clear()
	for q in range(-5, -2):
		terrain["%d,0" % q] = "neb"
	for q in range(3, 6):
		terrain["%d,0" % q] = "storm"
	var w = WORLD.new()
	parent.add_child(w)
	BL.set_look("cine", false)
	await w.build(api.view(), {"hex_world": hw, "quality": "max", "seed": SEED, "environment": env, "key_light": key, "fac": "sunward"})
	var lm: Dictionary = w.landmark_info()
	var kd: Vector3 = lm.get("key_dir", Vector3.ZERO)
	var sc: Color = lm.get("sun_col", Color.WHITE)
	_check(lm.get("kind") == "deadstar" and sc.r > sc.g and sc.g > sc.b,
		"N2: deadstar board landmark carries warm Hollow Sun amber color (%s)" % str(sc))
	var fk_toward := fog_key.global_transform.basis.z.normalized()
	_check(fk_toward.dot(kd.normalized()) > 0.999 and fog_key.light_color.is_equal_approx(sc),
		"N2: LookFogKey aligns direction and color to live Hollow Sun landmark (fk=%s kd=%s col=%s vs %s)" % [str(fk_toward), str(kd), str(fog_key.light_color), str(sc)])
	var liv = w._living
	_check(liv != null, "living terrain built on deadstar board")
	if liv != null:
		for patch in liv._gas_patches:
			var label := "storm" if patch.storm else "nebula"
			var sv: Vector3 = (patch.mat as ShaderMaterial).get_shader_parameter("sun_v")
			var scol: Vector3 = (patch.mat as ShaderMaterial).get_shader_parameter("sun_col")
			_check(sv.normalized().dot(kd.normalized()) > 0.999
				and Vector3(sc.r, sc.g, sc.b).distance_to(scol) < 0.01,
				"N2/S2: %s card shader receives live landmark sun_v and sun_col" % label)
			if patch.fog_mat != null:
				var fsv: Vector3 = (patch.fog_mat as ShaderMaterial).get_shader_parameter("sun_v")
				var fcol: Vector3 = (patch.fog_mat as ShaderMaterial).get_shader_parameter("sun_col")
				_check(fsv.normalized().dot(kd.normalized()) > 0.999
					and Vector3(sc.r, sc.g, sc.b).distance_to(fcol) < 0.01,
					"N2/S2: %s fog shader receives live landmark sun_v and sun_col" % label)
		# Verify legacy cloud_hexes fallback is rose (never violet)
		var neb_cloud_ok := true
		for oc in w._old_clouds:
			var m := (oc as MultiMeshInstance3D).material_override as ShaderMaterial
			var is_storm_cloud := m != null and m.get_shader_parameter("storm") != null and float(m.get_shader_parameter("storm")) > 0.5
			if m != null and not is_storm_cloud:
				var clit: Vector3 = m.get_shader_parameter("c_lit")
				if clit.x <= clit.z * 2.0:
					neb_cloud_ok = false
		_check(neb_cloud_ok, "N2: legacy world.gd cloud_hexes nebula fallback is hydrogen rose, never violet-blue")
	parent.free()


func _check_storm_setup(living) -> void:
	var mm: MultiMesh = living._corona_mm
	_check(mm != null and mm.visible_instance_count == 0 and not living._corona_mmi.visible,
		"S2: storm setup prepares an idle corona batch before the first drain")
	if mm == null:
		return
	var state_before: int = living.rng.state
	# Headless has no draw. Exercise the same submission and cleanup explicitly.
	living._warm_storm_corona()
	living._update_storm_corona(false)
	_check(mm.visible_instance_count == 1 and living._corona_mmi.visible and mm.use_custom_data
		and mm.mesh.subdivide_width == LIVING.CORONA_SUBDIV and living._corona_mat.render_priority == 4
		and living._corona_mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		and RenderingServer.frame_post_draw.is_connected(living._finish_corona_warmup),
		"S2: the live subdivided corona draw survives idle updates until frame_post_draw")
	RenderingServer.frame_post_draw.disconnect(living._finish_corona_warmup)
	living._finish_corona_warmup()
	_check(mm.visible_instance_count == 0 and not living._corona_mmi.visible and living.rng.state == state_before
		and living._corona_arcs.is_empty() and living._storm_patches[0].pending.is_empty(),
		"S2: warmup leaves no draw, drain or RNG change")
	for amount in [0, 1, 8, 10, 0, 0]:
		var fs: Array = []
		for i in amount:
			fs.append(Vector4(i, 0, 0, (i + 1) * 0.1))
		living._set_flashes(fs)
		for mat in living.storm_mats:
			var count: int = mat.get_shader_parameter("flash_count")
			var valid := count == mini(8, amount)
			if count > 0:
				var values: Array = mat.get_shader_parameter("flashes")
				valid = valid and values.size() == 8 and values[0].x == amount - 1 and values[count - 1].x == amount - count
			_check(valid, "S2: cards and fog use only the strongest active flashes (%d of %d)" % [count, amount])


# The filaments that show anything. The headless renderer keeps no MultiMesh data, so this reads the slots it is fed from.
func _lit_filaments(living) -> Array:
	var lit := []
	for fp in living._filament_patches:
		for s in fp.slots:
			if float(s.amp) != 0.0:
				lit.append(s.amp)
	return lit


# Issue 4137 (Ryan's playtest #012): every strike is a new bolt. Its seed picks another row of the braid atlas with its own
# mirroring and crop, its place moves inside the same storm hex, the gaps vary, and it goes fully dark again.
func _check_strikes(living, gfx) -> void:
	var fp: Dictionary = living._filament_patches[0]
	var layout: int = living.rng.state
	var seeds := {}
	var places := {}
	var rows := {}
	var gaps := []
	var last := {}
	var inside := true
	var moved := true
	var dark := true
	var struck := 0
	for _c in 24:
		fp.next = gfx.now
		living._process(0.0)
		gaps.append(float(fp.next) - gfx.now)
		fp.next = INF
		for i in fp.slots.size():
			var s: Dictionary = fp.slots[i]
			if float(s.start) < gfx.now:
				continue
			struck += 1
			var at: Vector3 = s.pos
			var row := int(float(s.seed) * 4.0)
			seeds[s.seed] = true
			places[at.snapped(Vector3.ONE * 0.01)] = true
			rows[row] = true
			inside = inside and Vector2(at.x - s.home.x, at.z - s.home.z).length() < 8.66 and s.min_y >= -1.1 and s.max_y <= 11.1
			if last.has(i):
				moved = moved and row != last[i].row and at.distance_to(last[i].at) > 0.1
			last[i] = {"row": row, "at": at}
		gfx.now += 1.2
		living._process(0.0)
		dark = dark and _lit_filaments(living).is_empty()
	_check(struck >= 48 and seeds.size() == struck and places.size() == struck and rows.size() == 4,
		"S2 strikes: %d strikes drew %d seeds, %d places and %d atlas rows" % [struck, seeds.size(), places.size(), rows.size()])
	_check(moved, "S2 strikes: a slot never repeats its last braid row or its last place")
	_check(inside, "S2 strikes: every strike stays inside its own storm hex and the storm height band")
	_check(dark, "S2 strikes: a spent strike goes back to fully dark")
	_check(gaps.min() >= 1.35 - 1e-3 and gaps.max() <= 4.8 + 1e-3 and gaps.max() - gaps.min() > 1.0,
		"S2 strikes: gaps between cascades vary (%.2f to %.2f s)" % [gaps.min(), gaps.max()])
	_check(living.rng.state == layout, "S2 strikes: the layout random stream is never drawn from")


func _check_capture_weather(living, gfx) -> void:
	var fp: Dictionary = living._filament_patches[0]
	var center: Vector3 = fp.center
	var focus: Vector3 = fp.slots[0].pos
	for target in [focus, center]:
		# The captures pause the world while combat setup advances gfx.now.
		gfx.now += 0.8
		GAS_CAPTURE._stage_weather(living, true, center, target)
		var phases := []
		for slot in fp.slots:
			if slot.amp > 0.65:
				phases.append(slot.travel)
		phases.sort()
		_check(phases.size() == 3 and phases[0] > 0.15 and phases[2] < 0.50
			and phases[1] - phases[0] > 0.1 and phases[2] - phases[1] > 0.1,
			"S2 capture: three staggered arcs near peak on the FX clock (%s)" % str(phases))
		for mat in living.storm_mats:
			_check(mat.get_shader_parameter("flash_count") == 3,
				"S2 capture: storm cards and fog see the same three active surges")
	GAS_CAPTURE._stage_weather(living, false, center, focus)
	for mat in living.storm_mats:
		_check(mat.get_shader_parameter("flash_count") == 0, "N2 capture: no residual storm flashes")


func _check_bank_spread(living, gfx, board) -> void:
	var bank := []
	var origin: Vector3 = board.hex_world(0, 0)
	var bounds := Rect2(Vector2(origin.x, origin.z), Vector2.ZERO)
	for q in 5:
		for r in 4:
			var point: Vector3 = board.hex_world(q, r)
			bank.append(point)
			bounds = bounds.expand(Vector2(point.x, point.z))
	living.rng.seed = SEED
	living._build_ion_filaments(bank)
	var fp: Dictionary = living._filament_patches.back()
	var slots: Array = fp.slots
	_check(slots.size() >= 16, "20-hex Max bank has %d filament slots" % slots.size())
	if slots.is_empty():
		return
	var first: Vector3 = slots[0].pos
	var coverage := Rect2(Vector2(first.x, first.z), Vector2.ZERO)
	for slot in slots:
		coverage = coverage.expand(Vector2(slot.pos.x, slot.pos.z))
	_check(coverage.size.x >= 0.75 * bounds.size.x and coverage.size.y >= 0.75 * bounds.size.y,
		"Filaments cover at least 75 percent of both bank axes (%s of %s)" % [coverage.size, bounds.size])
	for capture in [false, true]:
		var starts := []
		var closest := INF
		var valid := true
		for i in slots.size():
			gfx.now += 2.2
			if capture:
				GAS_CAPTURE._stage_weather(living, true, fp.center, slots[i].pos)
			else:
				living._start_filament_cascade(fp)
			# Sample after the last onset while the first arc is still active.
			var sample: float = living._bolt_now() + (0.0 if capture else 0.3)
			var active := []
			for j in slots.size():
				var slot: Dictionary = slots[j]
				if sample < slot.start or sample >= slot.start + slot.dur:
					continue
				active.append(j)
			if active.size() < 2 or active.size() > 3:
				valid = false
				continue
			active.sort_custom(func(a, b): return slots[a].start < slots[b].start)
			if active[0] in starts or (capture and (active.size() != 3 or active[0] != i)):
				valid = false
			starts.append(active[0])
			for j in range(1, active.size()):
				var gap: float = slots[active[j]].start - slots[active[j - 1]].start
				if gap < 0.07999 or gap > 0.11001:
					valid = false
				var a: Vector3 = slots[active[j]].pos
				for k in j:
					var b: Vector3 = slots[active[k]].pos
					closest = minf(closest, Vector2(a.x - b.x, a.z - b.z).length())
		var mode := "Capture" if capture else "Live"
		_check(valid, "%s cascades visit each starting slot once with staggered bolts" % mode)
		_check(closest >= 24.0, "%s closest simultaneous pair is %.2f units apart" % [mode, closest])


func _check_battle_states() -> void:
	OS.set_environment("VS_NEBULA_ROUTE", "fog")
	var api := API.new()
	_check(api.load_rules() == "", "rules load for battle state check")
	var scenarios: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/test/scenarios.json"))
	var scenario: Dictionary = scenarios["s1"].duplicate(true)
	scenario["alt"] = false
	scenario["enemies"] = ["h_interdictor"]
	api.new_battle_scenario(scenario, SEED)
	var terrain: Dictionary = api.R.B["terrain"]
	terrain.clear()
	for q in range(-5, -2):
		terrain["%d,0" % q] = "neb"
	for q in range(1, 4):
		terrain["%d,0" % q] = "storm"
	var enemies: Array = api.R.alive("enemy")
	enemies[0]["q"] = 2
	enemies[0]["r"] = 0

	var battle = BATTLE.new()
	battle.external = true
	battle.showcase = true
	battle.args["quality"] = "max"
	root.add_child(battle)
	# _begin awaits warmup frames. Freeze the FX clock before a cascade can
	# advance the seeded RNG, move the cursor or book flashes during setup.
	battle.gfx.manual = true
	await battle._begin(api)
	battle.cam.t = Vector3.ZERO
	battle.cam.r = 170.0
	battle.cam.snap()
	var living = battle.world._living
	_check(living != null, "live battle built world_living")
	if living == null:
		battle.free()
		return

	# Terrain time advanced independently during warmup. Only STEP drives it from here.
	living.clock = 0.0
	_check_storm_setup(living)

	# 1. N2 & S2 card counts and authored map bindings
	var neb_cards := 0
	var storm_cards := 0
	for child in living.get_children():
		if child is MultiMeshInstance3D:
			var mmi := child as MultiMeshInstance3D
			if mmi.name == "Nebula":
				neb_cards += mmi.multimesh.instance_count
				var nm := mmi.material_override as ShaderMaterial
				_check(nm.get_shader_parameter("billow_a") is Texture2D
					and nm.get_shader_parameter("billow_b") is Texture2D
					and nm.get_shader_parameter("billow_c") is Texture2D,
					"N2: Nebula MultiMesh binds billow_a, billow_b, billow_c Texture2Ds")
			elif mmi.name == "Storm":
				storm_cards += mmi.multimesh.instance_count
				var sm := mmi.material_override as ShaderMaterial
				_check(sm.get_shader_parameter("billow_a") is Texture2D
					and sm.get_shader_parameter("flow_tex") == load(LIVING.ION_FILAMENT_FLOW_PATH),
					"S2: Storm MultiMesh binds billow_a and ion_filament_flow Texture2Ds")
	_check(neb_cards == 18, "N2: 3-hex Max nebula has 5/hex + 1 veil + 2 hero dust cores = 18 cards (got %d)" % neb_cards)
	_check(storm_cards == 13, "S2: 3-hex Max storm has 4/hex + 1 veil = 13 cards (got %d)" % storm_cards)

	# 2. S2 zero vertical bolt_a/b/c clipart cards; batched IonFilaments + IonMotes present
	_check(living.bolt_style == "filament" and living.bolts.is_empty(),
		"S2: default bolt_style is 'filament' with 0 legacy bolt cards")
	var clipart_nodes := 0
	for child in living.get_children():
		if child is MeshInstance3D:
			var m := (child as MeshInstance3D).material_override as ShaderMaterial
			if m != null and (m.shader.code == LIVING.BOLT_FLIP_SHADER or m.shader.code == LIVING.BOLT_SHADER):
				clipart_nodes += 1
	_check(clipart_nodes == 0, "S2: zero vertical bolt_a/b/c clipart MeshInstance3Ds in scene")

	var fil_nodes: Array = living.find_children("IonFilaments", "MultiMeshInstance3D", false, false)
	var mote_nodes: Array = living.find_children("IonMotes", "MultiMeshInstance3D", false, false)
	_check(fil_nodes.size() == 1 and mote_nodes.size() == 1,
		"S2: 1 batched IonFilaments and 1 batched IonMotes MultiMeshInstance3D per storm patch")
	_check(living._filament_patches.size() == 1, "S2: filament patch state tracked")
	if not living._filament_patches.is_empty():
		var fp: Dictionary = living._filament_patches[0]
		var slots: Array = fp.slots
		_check(slots.size() >= 6 and slots.size() <= 10,
			"S2: storm patch carries 6 to 10 curved plasma filaments (got %d)" % slots.size())
		var all_in_band := true
		var all_non_vertical := true
		for s in slots:
			if float(s.min_y) < -1.1 or float(s.max_y) > 11.1:
				all_in_band = false
			var d: Vector3 = (s.b as Vector3) - (s.a as Vector3)
			var horiz := Vector2(d.x, d.z).length()
			if horiz <= absf(d.y) * 1.5:
				all_non_vertical = false
		_check(all_in_band, "S2: every plasma filament lies inside the storm height band y = -1..+11")
		_check(all_non_vertical, "S2: every plasma filament arches horizontally/obliquely (zero vertical sticks)")
		var fmat: ShaderMaterial = fp.mat
		_check(fmat.get_shader_parameter("flow_tex") == load(LIVING.ION_ARC_PATH),
			"S2: IonFilaments retains the separate lightning braid map")

	# 3. Idle state: dark filaments (issue 4137), zero storm flash spikes, hull corona hidden
	var gfx = battle.gfx
	for fp in living._filament_patches:
		fp.next = INF
	gfx.now += STEP
	living._process(STEP)
	_check(_lit_filaments(living).is_empty(), "S2 idle: every filament is fully dark (0.0) between strikes")
	_check_strikes(living, gfx)
	_check(living._corona_mmi == null or not living._corona_mmi.visible,
		"S2 idle: StormHullCorona hidden until storm_drained fires")
	_check_capture_weather(living, gfx)

	# 4. Mid-discharge cascade (Standard and Reduced Flashing) + WCAG < 3 flashes/s budget
	for reduced in [false, true]:
		battle.reduce_flashing = reduced
		gfx.reduce_flashing = reduced
		gfx._flashes.clear()
		gfx.flash_cands.clear()
		gfx.flash_area_logging = true
		gfx.flash_area_log.clear()
		for fp in living._filament_patches:
			fp.next = gfx.now
		var peak_amp := 0.0
		var saw_dur_ok := true
		var lit_storm_gas := false
		var saw_cyan_light := false
		var peak_sheet := 0.0
		for _f in 90:
			gfx.now += STEP
			living._process(STEP)
			for fp in living._filament_patches:
				fp.next = INF
				for s in fp.slots:
					peak_amp = maxf(peak_amp, float(s.amp))
					if float(s.start) > -1e8:
						var dur := float(s.dur)
						if dur < 0.44 or dur > 0.76:
							saw_dur_ok = false
				for l in fp.lights:
					var ol := l as OmniLight3D
					if ol.light_energy > 0.01 and ol.light_color.b > ol.light_color.r:
						saw_cyan_light = true
			for sm in living.storm_mats:
				var fl = sm.get_shader_parameter("flashes")
				if int(sm.get_shader_parameter("flash_count")) > 0 and fl is Array and not fl.is_empty() and (fl[0] as Vector4).w > 0.0:
					lit_storm_gas = true
					peak_sheet = maxf(peak_sheet, fl[0].w)
		var tag := "Reduced Flashing" if reduced else "Standard"
		_check(saw_dur_ok, "S2 %s: travelling filament surges run 0.45 to 0.75 s" % tag)
		_check(peak_amp <= 0.22 + 1e-4 if reduced else peak_amp > 0.65,
			"S2 %s: cascade peak amplitude obeys comfort cap (%.3f)" % [tag, peak_amp])
		_check(peak_sheet <= 0.22 + 1e-4 if reduced else peak_sheet > 0.90,
			"S2 %s: sheet lightning tracks the allowed surge strength (%.3f)" % [tag, peak_sheet])
		_check(lit_storm_gas and saw_cyan_light,
			"S2 %s: filament cascade lights storm clouds and electric-cyan hull bounce OmniLight3D" % tag)
		_check(gfx.flash_area_log.size() <= 3,
			"S2 %s: WCAG flash bookings stay strictly <= 3/s (%d booked)" % [tag, gfx.flash_area_log.size()])

	# 5. storm_drained hull corona: shares flash_at booking gate, obeys denial clamp & Reduced Flashing, expires cleanly
	var drain_pos: Vector3 = battle._pos(enemies[0]["id"])
	battle.reduce_flashing = false
	gfx.reduce_flashing = false
	gfx._flashes.clear()
	gfx.flash_cands.clear()
	gfx.flash_area_log.clear()
	var prepared_mat: ShaderMaterial = living._corona_mat
	LIVING.HULL.start_late_watch()
	battle._emit_storm_drain(enemies[0]["id"])
	_check(living._corona_arcs.is_empty(),
		"S2 storm_drained: corona waits for _present_storm_ticks flash_at booking before spawning")
	gfx.now += STEP
	living._process(STEP)
	LIVING.HULL.pause_late_watch()
	# A queued first-frame cleanup must never hide an actual drain.
	living._finish_corona_warmup()
	_check(living._corona_mat == prepared_mat and not str(LIVING.HULL.late_shader_names()).contains("ion hull corona"),
		"S2: first drain reuses the prepared corona with zero late corona shaders")
	_check(living._corona_mmi != null and living._corona_mmi.visible and living._corona_mm.visible_instance_count == 3,
		"S2 storm_drained: spawns 3 surface/hull-anchored St. Elmo's fire corona arcs")
	_check(gfx.flash_area_log.size() == 1,
		"S2 storm_drained: hull corona shares the tick's single flash_at booking (%d)" % gfx.flash_area_log.size())
	var booked_intensity: float = float(living._corona_arcs[0].get("intensity", 0.0)) if not living._corona_arcs.is_empty() else 0.0
	_check(is_equal_approx(booked_intensity, 1.0) and not bool(living._corona_arcs[0].get("soft", true)),
		"S2 storm_drained: booked Standard tick renders full corona intensity (%.2f)" % booked_intensity)
	_check(living._corona_mat.get_shader_parameter("flow_tex") == load(LIVING.ION_ARC_PATH),
		"S2 storm_drained: StormHullCorona retains the separate lightning braid map")
	# Advance past STORM_CORONA_LIFE (0.35 s) and STORM_TICK_LIFE (0.45 s) -> must expire cleanly
	for _k in 32:
		gfx.now += STEP
		living._process(STEP)
	_check(living._corona_arcs.is_empty() and living._corona_mm.visible_instance_count == 0 and not living._corona_mmi.visible,
		"S2 storm_drained: hull corona arcs expire cleanly after 0.35 s with zero leaks")
	# Standard mode with flash_at budget saturated (denies bright flash) -> corona clamps to soft sub-flash 0.22
	battle.reduce_flashing = false
	gfx.reduce_flashing = false
	gfx._flashes.clear()
	gfx.flash_cands.clear()
	gfx.flash_area_log.clear()
	var base_t: float = float(gfx.now) + 1.2
	gfx.now = base_t
	for k in 3:
		gfx.flash_at(drain_pos, base_t - 0.72 + float(k) * 0.26, 220.0, 0.0, 0.45)
	battle._emit_storm_drain(enemies[0]["id"])
	gfx.now = base_t + STEP
	living._process(STEP)
	var denied_flare: Dictionary = living._storm_patches[0].flares.back() if not living._storm_patches[0].flares.is_empty() else {}
	var denied_intensity: float = float(living._corona_arcs[0].get("intensity", 1.0)) if not living._corona_arcs.is_empty() else 1.0
	_check(bool(denied_flare.get("soft", false)),
		"S2 storm_drained (denied): shared flash_at budget denied bright flash in Standard mode")
	_check(living._corona_arcs.size() == 3 and bool(living._corona_arcs[0].get("soft", false)) and is_equal_approx(denied_intensity, 0.22),
		"S2 storm_drained (denied): hull corona obeys flash_at denial and clamps to soft sub-flash (%.2f)" % denied_intensity)
	for _k in 32:
		gfx.now += STEP
		living._process(STEP)
	_check(living._corona_arcs.is_empty() and not living._corona_mmi.visible,
		"S2 storm_drained (denied): denied corona expires cleanly")
	# Reduced Flashing softens corona via both soft intensity cap and calm uniform
	battle.reduce_flashing = true
	gfx.reduce_flashing = true
	battle._emit_storm_drain(enemies[0]["id"])
	gfx.now += STEP
	living._process(STEP)
	var calm_intensity: float = float(living._corona_arcs[0].get("intensity", 1.0)) if not living._corona_arcs.is_empty() else 1.0
	_check(is_equal_approx(float(living._corona_mat.get_shader_parameter("calm")), 1.0) and is_equal_approx(calm_intensity, 0.22),
		"S2 storm_drained: Reduced Flashing sets calm=1.0 and clamps corona intensity (%.2f)" % calm_intensity)
	for _k in 32:
		gfx.now += STEP
		living._process(STEP)
	_check(living._corona_arcs.is_empty() and not living._corona_mmi.visible,
		"S2 storm_drained: Reduced Flashing corona expires cleanly")

	_check_bank_spread(living, gfx, battle.board)
	battle.free()


func _run() -> void:
	OS.add_logger(_shader_log)
	_check_authored_textures()
	_check_shaders_and_palette()
	await _check_landmark_and_fog_alignment()
	await _check_battle_states()
	OS.remove_logger(_shader_log)
	_check(_shader_log.count == 0, "zero shader compilation errors (%d)" % _shader_log.count)
	print("nebula_storm_3129_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)
