extends SceneTree
# Issue 3140 (Refs #3245): 6-faction real-nozzle thrusters, recessed engine interiors, authored RCS mouths,
# shared hp_eng nozzle metadata contract, R372 violet-only & Chorus organic guards, and legacy GLB compatibility (headless).
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const FX_SHIP := preload("res://fx/fx_ship.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const SH := preload("res://fx/fx_shaders.gd")
const HULL := preload("res://fx/fx_hull.gd")
const SV := preload("res://render/ship_view.gd")
const TP := preload("res://fx/thrust_profile.gd")
const PODIUM := preload("res://ui/campaign/flagship_podium.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: look_moments.json row ids keep the old stems

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "thruster_nozzle_3140_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


# GLSL mix() for the Expression evaluator in _throttle_phase_jump.
func mix(a: float, b: float, t: float) -> float:
	return a + (b - a) * t


# Every `scene_t * <rate>` in a shader fragment, its rate resolved one level through `float name = ...;` and
# GLSL ternaries collapsed to their first branch, evaluated at throttle 0.50 and 0.51: the worst phase move in loops at
# the given scene_t. A fixed rate moves nothing; a rate that follows the throttle moves scene_t times its change.
func _throttle_phase_jump(src: String, scene_t: float) -> Dictionary:
	var names := ["burn", "tk", "throttle_k", "throat_burn", "pstyle"]
	var rx := RegEx.create_from_string("scene_t \\* (mix\\([^)]*\\)|[A-Za-z_][A-Za-z0-9_]*|[0-9.]+)")
	var paren_num := RegEx.create_from_string("\\(\\s*([-0-9.]+)\\s*\\)")
	var tern := RegEx.create_from_string("\\(([^()?]*)\\?([^():?]*):([^():?]*)\\)")
	var worst := 0.0
	var count := 0
	for m in rx.search_all(src):
		var e := m.get_string(1)
		var def := RegEx.create_from_string("float " + e + " = ([^;]*);").search(src) if e.is_valid_identifier() else null
		if def != null:
			e = def.get_string(1)
		for _i in 8:
			e = tern.sub(paren_num.sub(e, "$1", true), "($2)", true)
		var ex := Expression.new()
		if ex.parse(e, PackedStringArray(names)) != OK:
			worst = INF   # a rate this check cannot read is a failure, not a pass
			continue
		var r0 = ex.execute([0.50, 0.50, 0.50, 0.50, 0.0], self)
		var r1 = ex.execute([0.51, 0.51, 0.51, 0.51, 0.0], self)
		if ex.has_execute_failed() or not (r0 is float or r0 is int):
			worst = INF
			continue
		worst = maxf(worst, absf(float(r1) - float(r0)) * scene_t)
		count += 1
	return {"jump": worst, "rates": count}


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("  ok: " + msg)


func _box_mesh(size: Vector3) -> ArrayMesh:
	var bm := BoxMesh.new()
	bm.size = size
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	return am


func _build_fixture_ship(world: Node3D, fx: FX, sid: String, faction: String, hull_len: float,
		bell_specs: Array, include_rcs := true) -> Dictionary:
	var body := Node3D.new()
	body.name = "fixture_" + sid
	world.add_child(body)
	var hull_root := Node3D.new()
	hull_root.name = "hull"
	hull_root.scale = Vector3.ONE * hull_len
	body.add_child(hull_root)
	var mi := MeshInstance3D.new()
	mi.name = "hull_mesh"
	mi.mesh = _box_mesh(Vector3(1.0, 0.24, 0.34))
	hull_root.add_child(mi)
	for i in bell_specs.size():
		var spec: Dictionary = bell_specs[i]
		var hp := Node3D.new()
		hp.name = "hp_eng_%d" % i
		hp.position = spec["pos"]
		# Local -Z points aft along -X (+90 deg yaw about +Y rotates -Z -> -X).
		hp.rotation_degrees = Vector3(0.0, 90.0, 0.0)
		if spec.has("extras"):
			hp.set_meta("extras", spec["extras"])
		if spec.has("radius"):
			hp.set_meta("radius", spec["radius"])
		hull_root.add_child(hp)
	if include_rcs:
		for i in 2:
			var sgn := -1.0 if i == 0 else 1.0
			var rcs := Node3D.new()
			rcs.name = "hp_rcs_%d" % i
			rcs.position = Vector3(0.30, 0.02, sgn * 0.17)
			rcs.set_meta("extras", {"kind": "rcs", "side": "P" if sgn < 0.0 else "S"})
			hull_root.add_child(rcs)
	fx.add_ship(sid, body, {"faction": faction, "cls": "Cruiser" if hull_len < 18.0 else "Battleship",
		"size": 1.0, "meshes": [mi], "shielded": faction in ["sunward", "meridian", "hullbreakers", "glasswrights"],
		"cut_on_arrival": false})
	return {"body": body, "ship": fx.ships[sid]}


func _check_nozzle_metadata_contract(world: Node3D, fx: FX) -> void:
	# 1A. Fresh Sunward V16_37 export carrying full hp_eng_* nozzle geometry extras.
	var sun_specs := [
		{"pos": Vector3(-0.5, 0.0, -0.08), "extras": {"kind": "engine", "radius": 0.055, "shape": "circle",
			"width": 0.10, "height": 0.10, "aspect": 1.0, "recess": 0.026, "inner_r": 0.0275}},
		{"pos": Vector3(-0.5, 0.0, 0.08), "extras": {"kind": "engine", "radius": 0.055, "shape": "circle",
			"width": 0.10, "height": 0.10, "aspect": 1.0, "recess": 0.026, "inner_r": 0.0275}},
	]
	var rec_sun := _build_fixture_ship(world, fx, "v16_explicit", "sunward", 14.5, sun_specs)
	var s_sun = rec_sun["ship"]
	_check(s_sun.hull.nozzles_from_kit and s_sun.hull.nozzles.size() == 2,
		"_kit_nozzles parses explicit Sunward hp_eng_* metadata")
	var nz0: Dictionary = s_sun.hull.nozzles[0]
	_check(String(nz0["shape"]) == "circle"
		and is_equal_approx(float(nz0["r"]), 0.055 * 14.5)
		and is_equal_approx(float(nz0["width"]), 0.10 * 14.5)
		and is_equal_approx(float(nz0["height"]), 0.10 * 14.5)
		and is_equal_approx(float(nz0["aspect"]), 1.0)
		and is_equal_approx(float(nz0["recess"]), 0.026 * 14.5)
		and is_equal_approx(float(nz0["inner_r"]), 0.0275 * 14.5),
		"_kit_nozzles scales radius/width/height/recess/inner_r by hull scale and keeps aspect dimensionless")

	# 1B. Backwards-compatible fallback when an already-installed GLB carries only radius.
	var legacy_specs := [
		{"pos": Vector3(-0.5, 0.0, 0.0), "extras": {"kind": "engine", "radius": 0.06}},
	]
	var rec_leg := _build_fixture_ship(world, fx, "v17_legacy_glb", "sunward", 21.0, legacy_specs)
	var nz_leg: Dictionary = rec_leg["ship"].hull.nozzles[0]
	var r_leg: float = 0.06 * 21.0
	_check(String(nz_leg["shape"]) == "circle"
		and is_equal_approx(float(nz_leg["width"]), r_leg * 2.0)
		and is_equal_approx(float(nz_leg["height"]), r_leg * 2.0)
		and is_equal_approx(float(nz_leg["aspect"]), 1.0)
		and is_equal_approx(float(nz_leg["recess"]), r_leg * 0.44)
		and is_equal_approx(float(nz_leg["inner_r"]), r_leg * 0.50),
		"_kit_nozzles infers circle shape, recess and inner_r cleanly on installed radius-only GLBs")

	# 1C. Meridian rectangular aperture compatibility.
	var rect_specs := [
		{"pos": Vector3(-0.5, 0.0, 0.0), "extras": {"kind": "engine", "radius": 0.04, "aperture": [0.09, 0.03]}},
	]
	var rec_rect := _build_fixture_ship(world, fx, "h9_aperture", "meridian", 14.5, rect_specs)
	var nz_rect: Dictionary = rec_rect["ship"].hull.nozzles[0]
	_check(String(nz_rect["shape"]) == "rect"
		and is_equal_approx(float(nz_rect["width"]), 0.09 * 14.5)
		and is_equal_approx(float(nz_rect["height"]), 0.03 * 14.5)
		and is_equal_approx(float(nz_rect["aspect"]), 3.0)
		and nz_rect.has("aperture"),
		"_kit_nozzles stays 100% compatible with Meridian aperture extras and infers rect shape")

	# 1D. Null/blank shape and numeric extras fall back cleanly (Gemini catch: no "null" literal shape or crash).
	var null_specs := [
		{"pos": Vector3(-0.5, 0.0, -0.05), "extras": {"kind": "engine", "radius": 0.05, "shape": null, "recess": null, "inner_r": null}},
		{"pos": Vector3(-0.5, 0.0, 0.05), "extras": {"kind": "engine", "radius": 0.05, "shape": "null", "aperture": [0.08, 0.03]}},
	]
	var rec_null := _build_fixture_ship(world, fx, "null_shape_guard", "sunward", 14.5, null_specs)
	var nzs_null: Array = rec_null["ship"].hull.nozzles
	_check(nzs_null.size() == 2 and String(nzs_null[0]["shape"]) == "circle" and String(nzs_null[1]["shape"]) == "rect"
		and float(nzs_null[0]["recess"]) > 0.0 and float(nzs_null[0]["inner_r"]) > 0.0,
		"_kit_nozzles guards null/literal-null shape and numeric extras cleanly and falls back to circle/rect")

	for sid in ["v16_explicit", "v17_legacy_glb", "h9_aperture", "null_shape_guard"]:
		fx.remove_ship(sid)
	for rec in [rec_sun, rec_leg, rec_rect, rec_null]:
		(rec["body"] as Node).free()


func _check_sunward_parked_and_cruise(world: Node3D, fx: FX) -> void:
	# Shader contracts for RULEBOOK 6.9a authored recessed furnace throat and multi-stop forged-iron combustion plume.
	_check(SH.SPRITE.contains("uniform float throat_mode") and SH.SPRITE.contains("uniform float throat_burn")
		and SH.SPRITE.contains("uniform sampler2D throat_atlas") and SH.SPRITE.contains("uniform sampler2D throat_thick")
		and SH.SPRITE.contains("deep_coal") and SH.SPRITE.contains("ember_liner")
		and not SH.SPRITE.contains("float coal = fbm"),
		"SH.SPRITE samples authored RTX 5080 throat_atlas/throat_thick with zero procedural fbm coal shader")
	_check(SH.RIBBON.contains("uniform sampler2D plume_fields") and SH.RIBBON.contains("uniform vec4 plume_ramp[4]")
		and not SH.RIBBON.contains("float shock_wave = spow"),
		"SH.RIBBON samples the authored drive burn (plume_fields) with the faction's four-stop ramp and zero procedural shock_wave")

	var specs := [
		{"pos": Vector3(-0.5, 0.0, -0.09), "extras": {"kind": "engine", "radius": 0.055, "shape": "circle",
			"width": 0.10, "height": 0.10, "aspect": 1.0, "recess": 0.026, "inner_r": 0.0275}},
		{"pos": Vector3(-0.5, 0.0, 0.09), "extras": {"kind": "engine", "radius": 0.055, "shape": "circle",
			"width": 0.10, "height": 0.10, "aspect": 1.0, "recess": 0.026, "inner_r": 0.0275}},
	]
	var rec := _build_fixture_ship(world, fx, "v16_pilot", "sunward", 14.5, specs)
	var s = rec["ship"]

	# Layout invariants: recessed inside the bell, zero r*5.0 corona, bounded inside bell diameter.
	_check(s._sunward_nozzle_layout.size() == 2, "Sunward builds nozzle layout records for every bell")
	var lay: Dictionary = s._sunward_nozzle_layout[0]
	var r: float = float(lay["r"])
	var recess: float = float(lay["recess"])
	var nd: Vector3 = lay["d"]
	var throat_along: float = ((lay["throat_p"] as Vector3) - (lay["p"] as Vector3)).dot(nd)
	var plume_along: float = ((lay["plume_p"] as Vector3) - (lay["p"] as Vector3)).dot(nd)
	_check(throat_along < -recess * 0.25 and plume_along < -recess * 0.25,
		"Sunward throat glow and plume root sit strictly recessed inside the bell (%.3f, %.3f vs recess %.3f)"
		% [throat_along, plume_along, recess])
	_check(float(lay["throat_d"]) < r * 1.60 and not bool(lay["has_corona"]),
		"Sunward throat stays strictly inside the dark iron bell rim (d=%.3f < 1.6*r=%.3f) with zero white corona"
		% [float(lay["throat_d"]), r * 1.60])
	# Issue 3904: the ribbon is a strip round the authored flame; the visible flame root (flame_w) is what stays inside
	# the bell.
	_check(float(lay["flame_w"]) < r * 1.75 and is_equal_approx(float(lay["w1"]), float(lay["w0"]) * 1.05)
		and is_equal_approx(float(lay["w0"]) * FX_SHIP.PLUME_FLAME_FRAC, float(lay["flame_w"])),
		"Sunward cruise flame stays bounded inside the circular bell diameter (flame=%.3f, ribbon=%.3f, 2r=%.3f)"
		% [float(lay["flame_w"]), float(lay["w0"]), r * 2.0])
	_check(is_equal_approx(float(s._eng_mat.get_shader_parameter("throat_mode")), 1.0)
		and s._eng_mat.get_shader_parameter("throat_atlas") is Texture2D
		and s._eng_mat.get_shader_parameter("throat_thick") is Texture2D
		and s._eng_rib_mat.get_shader_parameter("plume_fields") is Texture2D,
		"Sunward engine core and plume materials activate throat_mode=1.0 and bind authored RTX 5080 textures")

	# Parked state: zero external tail ribbon, zero flying embers, zero trail, banked amber throat glow on.
	fx.set_engine("v16_pilot", 0.3)
	for _i in 40:
		fx.step(0.05)
	var p_throat_gate := float(s._eng_mat.get_shader_parameter("gate"))
	var p_throat_burn := float(s._eng_mat.get_shader_parameter("throat_burn"))
	var p_rib_gate := float(s._eng_rib_mat.get_shader_parameter("gate"))
	var p_rib_len := float(s._eng_rib_mat.get_shader_parameter("lenk"))
	var p_rib_tk := float(s._eng_rib_mat.get_shader_parameter("throttle_k"))
	var parked_clean: bool = not s._eng_node.has_node("fx_drive_sparks")
	var parked_trail_vis := false
	for tr in s._trails:
		if (tr["mi"] as MeshInstance3D).visible or not (tr["hist"] as Array).is_empty():
			parked_trail_vis = true
	_check(p_throat_gate > 0.45 and p_throat_gate < 0.90 and is_zero_approx(p_throat_burn),
		"Sunward parked holds banked coal-bed furnace throat glow (gate=%.2f, burn=%.2f)" % [p_throat_gate, p_throat_burn])
	_check(is_zero_approx(p_rib_gate) and is_zero_approx(p_rib_len) and is_zero_approx(p_rib_tk)
		and parked_clean and not parked_trail_vis,
		"Sunward parked has zero external plume tail, zero ember leaks, and zero idle trail")

	# Cruise state: roaring white-gold throat + full layered combustion plume + moving trail.
	fx.set_engine("v16_pilot", 1.6)
	for _i in 30:
		(rec["body"] as Node3D).position.x += 0.9
		fx.step(0.05)
	var c_throat_gate := float(s._eng_mat.get_shader_parameter("gate"))
	var c_throat_burn := float(s._eng_mat.get_shader_parameter("throat_burn"))
	var c_rib_gate := float(s._eng_rib_mat.get_shader_parameter("gate"))
	var c_rib_len := float(s._eng_rib_mat.get_shader_parameter("lenk"))
	var c_spark_ok: bool = not s._eng_node.has_node("fx_drive_sparks")
	var cruise_trail_vis := false
	for tr in s._trails:
		if (tr["mi"] as MeshInstance3D).visible and (tr["hist"] as Array).size() >= 3:
			cruise_trail_vis = true
	_check(c_throat_gate > 1.3 and c_throat_burn > 0.95 and c_rib_gate > 1.3 and c_rib_len > 1.0
		and c_spark_ok and cruise_trail_vis,
		"Sunward cruise ramps throat, combustion plume, and nozzle-anchored trail (throat=%.2f/%.2f, rib=%.2f/%.2f)"
		% [c_throat_gate, c_throat_burn, c_rib_gate, c_rib_len])

	# Unified twin-bore RCS check: authored Mantaflow gas + real twin physical bore origins across movement and recoil.
	var rcs_draw := SH.RCS_JET.get_slice("void fragment()", 1)   # issue 4154: no kind draws its jet in code
	_check(SH.RCS_JET.contains("uniform sampler2D rcs_atlas") and SH.RCS_JET.contains("uniform sampler2D rcs_thick")
		and not rcs_draw.contains("fbm(") and not rcs_draw.contains("exp(")
		and not SH.RCS_JET.contains("bore_split") and not SH.RCS_JET.contains("float yb = abs"),
		"SH.RCS_JET samples authored RTX 5080 vent flipbooks with zero fake camera-strip bore_split")
	var bore_offs: Array[Vector3] = SV.sunward_rcs_bore_offsets(Vector3(0, 0, 1), 14.5)
	_check(bore_offs.size() == 2 and bore_offs[0].distance_to(bore_offs[1]) > 0.10
		and is_zero_approx(bore_offs[0].dot(Vector3(0, 0, 1))) and is_zero_approx(bore_offs[1].dot(Vector3(0, 0, 1))),
		"Sunward RCS computes two real physical bore origins spaced along the hull tangent (sep=%.3f)"
		% bore_offs[0].distance_to(bore_offs[1]))
	var move_spec := SV.rcs_jet_spec("sunward", 14.5, 1.0, true, 0.5, 0.0, true, 1.0)
	var move_jet := SV.build_rcs_jet("sunward", Vector3(0, 0, 1), float(move_spec["len"]),
		float(move_spec["w_root"]), float(move_spec["w_tip"]), float(move_spec["alpha"]), 0.25)
	var move_mat := move_jet.material_override as ShaderMaterial
	_check(int(move_spec["bore_count"]) == 2
		and move_mat != null and move_mat.get_shader_parameter("rcs_atlas") is Texture2D
		and float(move_spec["w_tip"]) / maxf(float(move_spec["len"]), 1e-4) <= 0.35
		and float(move_spec["len"]) <= 14.5 * 0.13 + 0.01,
		"Sunward movement RCS uses compact authored single-bore jet x2 (len=%.2f, w_tip/len=%.2f, bores=%d)"
		% [float(move_spec["len"]), float(move_spec["w_tip"]) / maxf(float(move_spec["len"]), 1e-4), int(move_spec["bore_count"])])

	# Trigger a real hull-hit recoil reaction on the Sunward ship so fx_ship._rcs fires two real bore emitters per thruster.
	s.hit_react(fx, 6.0, Vector3(4.5, 0.4, 2.0), Vector3(0.0, 0.0, -1.0), "hull")
	for _i in 6:
		fx.step(0.05)
	_check(s.recoil_rcs_count > 0 and s._recoil_jets.size() >= 2,
		"Sunward recoil RCS fires paired twin-bore emitters (events=%d, live_bores=%d)"
		% [s.recoil_rcs_count, s._recoil_jets.size()])
	if s._recoil_jets.size() >= 2:
		var rec_mi0 := s._recoil_jets[0]["n"] as MeshInstance3D
		var rec_mi1 := s._recoil_jets[1]["n"] as MeshInstance3D
		var bore_sep: float = (s._recoil_jets[0]["p"] as Vector3).distance_to(s._recoil_jets[1]["p"] as Vector3)
		_check(rec_mi0 != null and rec_mi1 != null and rec_mi0.mesh == SV._rcs_quad_mesh()
			and rec_mi0.material_override == move_jet.material_override
			and bore_sep > 0.10,
			"Sunward movement and recoil RCS share the authored ShaderMaterial and place two distinct bore origins (sep=%.3f)"
			% bore_sep)
	# Stop further recoil bursts and step past jet lifetime to confirm recoil jets age and free cleanly.
	s._show_rcs = false
	for _i in 15:
		fx.step(0.05)
	_check(s._recoil_jets.is_empty(), "Sunward unified recoil RCS jets expire and free cleanly on the effect clock")

	# Real ShipView.play_glide turn path (Artoo catch): hull actually rotates while _glide_thrusters fires
	# twin-bore attitude thrusters and live jets stay locked onto the rotating authored hp_rcs_* nozzle.
	const TURN_FIXTURE := "res://fx/test/fixtures/thruster_3140_turn_hull.tscn"
	var turn_root := Node3D.new()
	turn_root.name = "V16_37_TurnFixture"
	var turn_mesh := MeshInstance3D.new()
	var turn_box := BoxMesh.new()
	turn_box.size = Vector3(1.0, 0.25, 0.35)
	turn_mesh.mesh = turn_box
	turn_root.add_child(turn_mesh)
	turn_mesh.owner = turn_root
	var turn_core := Node3D.new()
	turn_core.name = "hp_core"
	turn_root.add_child(turn_core)
	turn_core.owner = turn_root
	# Four corner twin-bore RCS hardpoints (-Z points outward from each flank).
	var rcs_specs := [
		["hp_rcs_0", Vector3(0.32, 0.02, 0.175), Vector3(0.0, 180.0, 0.0), "S"],
		["hp_rcs_1", Vector3(0.32, 0.02, -0.175), Vector3(0.0, 0.0, 0.0), "P"],
		["hp_rcs_2", Vector3(-0.32, 0.02, 0.175), Vector3(0.0, 180.0, 0.0), "S"],
		["hp_rcs_3", Vector3(-0.32, 0.02, -0.175), Vector3(0.0, 0.0, 0.0), "P"],
	]
	for rs in rcs_specs:
		var rcs_hp := Node3D.new()
		rcs_hp.name = str(rs[0])
		rcs_hp.position = rs[1]
		rcs_hp.rotation_degrees = rs[2]
		rcs_hp.set_meta("extras", {"kind": "rcs", "side": str(rs[3])})
		turn_root.add_child(rcs_hp)
		rcs_hp.owner = turn_root
	var turn_scene := PackedScene.new()
	turn_scene.pack(turn_root)
	turn_root.free()
	turn_scene.take_over_path(TURN_FIXTURE)
	var prev_manifest = SV._manifest
	SV._manifest = {"ships": {"V16_37": {"res": TURN_FIXTURE}}}
	var sv_turn := SV.new()
	world.add_child(sv_turn)
	sv_turn.set_process(false)
	sv_turn.setup({"id": "v16_turn", "fac": "sunward", "cls": "Cruiser", "facing": 0}, Vector3.ZERO)
	SV._manifest = prev_manifest
	sv_turn.fx_clock = fx
	var yaw0: float = sv_turn.rotation.y
	var live_nozzle: Vector3 = sv_turn._jet_analysed_point(Vector3(sv_turn.L * 0.4, 0.2, sv_turn.half_w), Vector3(0, 0, 1))
	var rcs_counts: Dictionary = sv_turn.attach.attach_counts.get("rcs", {}) if sv_turn.attach != null else {}
	var live_jet := SV.build_rcs_jet("sunward", Vector3(0, 0, 1), 1.6, 0.35, 0.58, 0.75, 0.2)
	live_jet.top_level = true
	sv_turn.add_child(live_jet)
	sv_turn.puffs.append({"n": live_jet, "rcs": true, "t": 0.0, "life": 0.6, "style": "gas",
		"nozzle": live_nozzle, "out": Vector3(0, 0, 1)})
	sv_turn.play_glide([{"kind": "turn", "yaw": yaw0 - deg_to_rad(60.0), "w": 1.0}], 0.65,
		{"mass": 0.72, "thrusters": true, "duration": 0.90})
	for _i in 18:
		fx.step(1.0 / 60.0)
		sv_turn._step_motion(1.0 / 60.0)
	var turned_deg := rad_to_deg(absf(angle_difference(yaw0, sv_turn.rotation.y)))
	var want_pos: Vector3 = sv_turn.to_global(sv_turn._jet_motion() * live_nozzle)
	var want_dir: Vector3 = sv_turn.global_transform.basis.orthonormalized() * (sv_turn._jet_motion().basis * Vector3(0, 0, 1)).normalized()
	_check(turned_deg > 10.0 and sv_turn.jet_count > 0
		and int(rcs_counts.get("hp", 0)) >= 1 and int(rcs_counts.get("ray", 0)) == 0
		and live_jet.global_position.distance_to(want_pos) < 0.002
		and (live_jet.get_instance_shader_parameter("jet_dir") as Vector3).is_equal_approx(want_dir),
		"Sunward real play_glide turn rotates hull (%.1f deg), fires couple jets (%d) from authored hp_rcs (hp=%d ray=%d), and keeps twin-bore jets locked to rotating nozzle"
		% [turned_deg, sv_turn.jet_count, int(rcs_counts.get("hp", 0)), int(rcs_counts.get("ray", 0))])
	sv_turn.clear_rcs_puffs()
	sv_turn.free()

	# Sunward 2-frame death flare preservation (Artoo catch / death_retirement_check) + dead/gone recoil jet cleanup (Gemini catch).
	var dead_rec := _build_fixture_ship(world, fx, "v16_death_flare", "sunward", 14.5, specs)
	var ds = dead_rec["ship"]
	var dead_body := dead_rec["body"] as Node3D
	fx.set_engine("v16_death_flare", 1.6)
	for _i in 10:
		dead_body.position.x += 0.5
		fx.step(0.05)
	var flare_jet := SV.build_rcs_jet("sunward", Vector3(0, 0, 1), 1.4, 0.3, 0.5, 0.8, 0.3)
	dead_body.add_child(flare_jet)
	ds._recoil_jets.append({"n": flare_jet, "p": Vector3.ZERO, "d": Vector3(0, 0, 1), "t": 0.0, "life": 0.5})
	fx.death("v16_death_flare", "dark")
	fx.step(0.01)
	var flare_throat: float = ds._eng_gate_written
	var flare_rib: float = ds._eng_rib_gate_written
	_check(flare_throat > 1.0 and flare_rib > 1.0 and ds._recoil_jets.is_empty()
		and not flare_jet.visible and flare_jet.is_queued_for_deletion(),
		"Sunward preserves 2-frame death flare (>1.0: throat=%.2f, rib=%.2f) and immediately retires recoil jets on death"
		% [flare_throat, flare_rib])
	fx.step(0.05)
	_check(is_zero_approx(ds._eng_gate_written) and is_zero_approx(ds._eng_rib_gate_written),
		"Sunward shuts both throat and plume gates to 0.0 cleanly once the 2-frame death flare expires (throat=%.2f, rib=%.2f)"
		% [ds._eng_gate_written, ds._eng_rib_gate_written])
	# Also guard _step_recoil_jets when gone and root is removed from tree.
	var gone_jet := SV.build_rcs_jet("sunward", Vector3(0, 0, 1), 1.4, 0.3, 0.5, 0.8, 0.4)
	world.add_child(gone_jet)
	ds.dead = false
	ds.gone = true
	world.remove_child(dead_body)
	ds._recoil_jets.append({"n": gone_jet, "p": Vector3.ZERO, "d": Vector3(0, 0, 1), "t": 0.0, "life": 0.5})
	ds._step_recoil_jets(0.01)
	_check(ds._recoil_jets.is_empty() and not gone_jet.visible and gone_jet.is_queued_for_deletion(),
		"Sunward _step_recoil_jets safely retires jets when gone and detached without calling to_world/dir_world")
	fx.remove_ship("v16_death_flare")
	dead_body.free()
	# Codex Blocker #1: parent recoil jets under the ACTUAL root, free root (freeing child jets with it),
	# then run both _step_recoil_jets and ship teardown (fx.remove_ship) without freed-object cast crashes.
	var free_rec := _build_fixture_ship(world, fx, "v16_freed_child_jet", "sunward", 14.5, specs)
	var fs = free_rec["ship"]
	var free_body := free_rec["body"] as Node3D
	var child_jet_step := SV.build_rcs_jet("sunward", Vector3(0, 0, 1), 1.4, 0.2, 0.4, 0.8, 0.5)
	var child_jet_td := SV.build_rcs_jet("sunward", Vector3(0, 0, 1), 1.4, 0.2, 0.4, 0.8, 0.6)
	free_body.add_child(child_jet_step)
	free_body.add_child(child_jet_td)
	fs._recoil_jets.append({"n": child_jet_step, "p": Vector3.ZERO, "d": Vector3(0, 0, 1), "t": 0.0, "life": 0.5})
	free_body.free()
	fs._step_recoil_jets(0.01)
	var step_cleared: bool = fs._recoil_jets.is_empty()
	fs._recoil_jets.append({"n": child_jet_td, "p": Vector3.ZERO, "d": Vector3(0, 0, 1), "t": 0.0, "life": 0.5})
	fx.remove_ship("v16_freed_child_jet")
	var td_complete: bool = fs._recoil_jets.is_empty() and fs.gone and (not is_instance_valid(fs._eng_node) or fs._eng_node.is_queued_for_deletion())
	_check(step_cleared and td_complete,
		"Freed child recoil jets under freed root never crash _step_recoil_jets or abort teardown")

	move_jet.free()
	fx.remove_ship("v16_pilot")
	(rec["body"] as Node).free()


func _check_podium_and_non_sunward(world: Node3D, fx: FX) -> void:
	# Flagship podium / shipyard gantry recessed amber throat glow on Sunward A4 hull with radius metadata.
	var sv := SV.new()
	world.add_child(sv)
	sv.set_process(false)
	sv.fac = "sunward"
	sv.L = 14.5
	sv.hull_pivot = Node3D.new()
	sv.add_child(sv.hull_pivot)
	sv.hull = Node3D.new()
	sv.hull_pivot.add_child(sv.hull)
	sv._engines()
	var hp := Node3D.new()
	hp.name = "hp_eng_0"
	hp.position = Vector3(-7.25, 0.0, 0.0)
	hp.rotation_degrees = Vector3(0.0, 90.0, 0.0)
	hp.set_meta("extras", {"radius": 0.8, "recess": 0.36, "inner_r": 0.42})
	sv.hull.add_child(hp)
	var hp_null := Node3D.new()
	hp_null.name = "hp_eng_1"
	hp_null.position = Vector3(-7.25, 0.0, 0.6)
	hp_null.rotation_degrees = Vector3(0.0, 90.0, 0.0)
	hp_null.set_meta("extras", {"radius": null, "recess": null, "inner_r": null})
	sv.hull.add_child(hp_null)
	var hp_meta := Node3D.new()
	hp_meta.name = "hp_eng_2"
	hp_meta.position = Vector3(-7.25, 0.0, -0.6)
	hp_meta.rotation_degrees = Vector3(0.0, 90.0, 0.0)
	hp_meta.set_meta("extras", {"radius": null, "recess": null, "inner_r": null})
	hp_meta.set_meta("radius", 0.8)
	sv.hull.add_child(hp_meta)
	var pod := PODIUM.new()
	pod._place_nozzle_glows(sv, true)
	var glow := sv.get_node_or_null("EngineGlow_hp_eng_0") as Sprite3D
	var glow_null := sv.get_node_or_null("EngineGlow_hp_eng_1") as Sprite3D
	var glow_meta := sv.get_node_or_null("EngineGlow_hp_eng_2") as Sprite3D
	var out_dir := -hp.global_basis.z.normalized()
	_check(glow != null and glow.visible and glow.texture == SV.sunward_throat_texture()
		and glow.modulate.r <= 1.0 and glow.modulate.r > glow.modulate.g
		and glow.modulate.g > glow.modulate.b
		and (glow.global_position - hp.global_position).dot(out_dir) < -0.05,
		"Shipyard/podium Sunward EngineGlow uses authored throat texture, sits recessed inside bell, and stays deep amber")
	_check(glow_null != null and glow_null.visible and glow_meta != null and glow_meta.visible
		and (glow_meta.global_position - hp_meta.global_position).dot(out_dir) < -0.05,
		"Shipyard/podium _place_nozzle_glows guards explicit null radius/inner_r/recess extras and falls back to node meta/defaults")
	# Also verify ShipView's own campaign-map parked Sunward recessed nozzle glow path (Codex Blocker #3).
	sv._build_sunward_nozzle_glows()
	sv.set_fallback_drive(0.0)
	_check(sv.nozzle_glows.size() == 3 and sv.nozzle_glows[0].visible
		and sv.nozzle_glows[0].texture == SV.sunward_throat_texture()
		and not sv.engines[0].visible and is_zero_approx(sv.engines[0].modulate.a),
		"ShipView campaign-map parked Sunward path hides detached dots and lights authored recessed hp_eng throat glows")
	pod.free()
	sv.free()

	# Phase 2 rollout (Issue 3140): all 5 remaining factions use recessed throat_mode + parked zero-tail gating +
	# backwards-compatible legacy radius-only GLB inference.
	var want_styles := {"meridian": 1, "hullbreakers": 2, "chorus": 3, "glasswrights": 4, "eclipse": 5}
	for fac in ["meridian", "hullbreakers", "glasswrights", "chorus", "eclipse"]:
		var rec := _build_fixture_ship(world, fx, "reg_" + fac, fac, 14.5,
			[{"pos": Vector3(-0.5, 0.0, 0.0), "extras": {"kind": "engine", "radius": 0.05}}])
		var sh = rec["ship"]
		fx.set_engine("reg_" + fac, 0.3)
		for _i in 30:
			fx.step(0.05)
		var tm_val := float(sh._eng_mat.get_shader_parameter("throat_mode"))
		var ts_val := int(roundf(float(sh._eng_mat.get_shader_parameter("throat_style"))))
		var tb_park := float(sh._eng_mat.get_shader_parameter("throat_burn"))
		var tg_park := float(sh._eng_mat.get_shader_parameter("gate"))
		var rib_park := float(sh._eng_rib_mat.get_shader_parameter("gate"))
		var trail_park_vis := false
		for tr in sh._trails:
			if (tr["mi"] as MeshInstance3D).visible:
				trail_park_vis = true
		fx.set_engine("reg_" + fac, 1.6)
		for _i in 30:
			fx.step(0.05)
		var tb_cruise := float(sh._eng_mat.get_shader_parameter("throat_burn"))
		var rib_cruise := float(sh._eng_rib_mat.get_shader_parameter("gate"))
		var rcs_mi := SV.build_rcs_jet(fac, Vector3(0, 0, 1), 2.0, 0.4, 1.0, 0.8, 0.5)
		var burst := (rcs_mi.material_override as ShaderMaterial).get_shader_parameter("rcs_atlas") as Texture2D
		var want_burst := SV.THRUST.rcs_fields(fac)
		if want_burst.is_empty():
			want_burst = "res://fx/atlases/death/cruiser/vent_color.png"
		var lay_ok: bool = sh._nozzle_layout.size() == 1 and not bool(sh._nozzle_layout[0].get("has_corona", true))
		var t_dot: float = ((sh._nozzle_layout[0]["throat_p"] as Vector3) - (sh._nozzle_layout[0]["p"] as Vector3)).dot(sh._nozzle_layout[0]["d"] as Vector3) if lay_ok else 1.0
		_check(is_equal_approx(tm_val, 1.0) and ts_val == int(want_styles[fac])
			and lay_ok and t_dot < -0.05
			and is_zero_approx(tb_park) and tg_park > 0.35 and is_zero_approx(rib_park) and not trail_park_vis
			and tb_cruise >= 0.99 and rib_cruise > 1.2
			and burst != null and burst.resource_path == want_burst,
			"Phase 2 faction %s recessed throat & parked->cruise rollout (style=%d, t_dot=%.3f, park_rib=%.2f, cruise_rib=%.2f, burst=%s)"
			% [fac, ts_val, t_dot, rib_park, rib_cruise, want_burst.get_file()])
		rcs_mi.free()
		fx.remove_ship("reg_" + fac)
		(rec["body"] as Node).free()


func _check_look_bench_rows() -> void:
	var raw := FileAccess.get_file_as_string("res://bench/look_moments.json")
	var parsed: Variant = JSON.parse_string(raw)
	_check(parsed is Dictionary, "look_moments.json parses cleanly as JSON")
	if not (parsed is Dictionary):
		return
	var by_id := {}
	for row in (parsed as Dictionary).get("rows", []):
		if row is Dictionary and row.has("id"):
			by_id[String(row["id"])] = row
	for id in ["t3140_V16_37", "t3140_V17_37", "t3140_V16_37_parked", "t3140_V16_37_cruise",
			"t3140_V16_37_turn", "t3140_V17_37_parked", "t3140_V17_37_cruise", "t3140_V17_37_turn"]:
		var has_row := by_id.has(id)
		var cams_ok := false
		if has_row:
			var cams: Array = (by_id[id] as Dictionary).get("cameras", [])
			var cam_ints: Array[int] = []
			for c in cams:
				cam_ints.append(int(c))
			cams_ok = cam_ints.has(170) and cam_ints.has(26)
		_check(has_row and cams_ok, "look_moments.json defines %s at cameras 170 and 26" % id)


# Issue 3904: the cruise plume blew out white and strobed white/grey because it looped a one-shot torpedo puff; the
# throat poked past the bell lip as a camera-facing disc. These pin the causes, not the look (the look is the bench).
func _check_drive_burn_3904(world: Node3D, fx: FX) -> void:
	# 1. The drive burn is its own authored, looping flipbook, and every frame carries the same energy (no strobe source).
	var tex = load(FX.DRIVE_PLUME_FIELDS)
	var img: Image = tex.get_image() if tex is Texture2D else null
	_check(img != null and img.get_width() == img.get_height() and img.get_width() >= 1024,
		"lw_drive_plume fields atlas loads as a square 4x4 flipbook (%s)" % (str(img.get_size()) if img != null else "missing"))
	if img != null:
		if img.is_compressed():
			img.decompress()
		var tile := img.get_width() / 4
		var means: Array[Vector3] = []
		var step := maxi(tile / 64, 1)
		for f in 16:
			var ox := (f % 4) * tile
			var oy := (f / 4) * tile
			var acc := Vector3.ZERO
			var n := 0
			for y in range(0, tile, step):
				for x in range(0, tile, step):
					var c := img.get_pixel(ox + x, oy + y)
					acc += Vector3(c.r * c.r, c.g * c.g, c.b * c.b)
					n += 1
			means.append(acc / float(maxi(n, 1)))
		var flat := true
		var worst := 0.0
		for ch in 3:
			var lo := INF
			var hi := 0.0
			for m in means:
				lo = minf(lo, m[ch])
				hi = maxf(hi, m[ch])
			worst = maxf(worst, hi / maxf(lo, 1e-6))
			flat = flat and lo > 0.0005 and hi / lo < 1.25
		_check(flat, "every drive-burn frame carries the same core, body and wash energy (worst frame ratio %.3f < 1.25)" % worst)
	# 2. The ribbon reads all 16 frames and wraps 15 -> 0 (the bake loops), never the one-shot torpedo puff.
	var frag := SH.RIBBON.get_slice("void fragment()", 1)
	var plume_src := frag.get_slice("if (engine_plume && (k == 0 || k == 3)) {", 1).get_slice("} else if (k == 0 || k == 3) {", 0)
	_check(plume_src.contains("* 16.0;") and plume_src.contains("mod(p0 + 1.0, 16.0)") and plume_src.contains("plume_fields")
		and not plume_src.contains("plume_atlas") and not plume_src.contains("pt.r * 3.8")
		and not plume_src.contains("float inner_core") and not plume_src.contains("exp(-xc"),
		"every faction's main plume samples the looping authored burn (16 frames, seamless wrap), no torpedo puff, no code-drawn layers")
	_check(plume_src.contains("float vis_px = max(vInfo2.y, 9.0);") and plume_src.contains("1.0 - smoothstep(12.0, 30.0, vInfo2.y)")
		and plume_src.contains("* sputter * far_lift;"),
		"a far drive (camera 170) keeps at least 9 px of burn and gets its mip-averaged core light back; close cameras unchanged")
	# Artoo on PR 3913: a loop rate that follows the throttle moves the phase by scene_t times the rate change, so at a
	# late effect clock a small throttle step scrubs many loops at once (a new strobe). Evaluate every flipbook rate in
	# the plume and throat code at a 0.01 throttle step with scene_t = 600 s; the phase may move by at most 0.01 loop.
	var throat_src := SH.SPRITE.get_slice("void fragment()", 1).get_slice("float bio_breath", 1).get_slice("add *= f_gain", 0)
	var plume_jump := _throttle_phase_jump(plume_src, 600.0)
	var throat_jump := _throttle_phase_jump(throat_src, 600.0)
	_check(plume_jump["rates"] > 0 and throat_jump["rates"] > 0 and plume_jump["jump"] <= 0.01 and throat_jump["jump"] <= 0.01,
		"a throttle step at a late effect clock never jumps the drive loops (scene_t 600 s, step 0.01: plume %.3f, throat %.3f loops over %d + %d rates)"
		% [plume_jump["jump"], throat_jump["jump"], plume_jump["rates"], throat_jump["rates"]])
	var fx_src := FileAccess.get_file_as_string("res://fx/fx.gd")
	_check(not fx_src.contains("\"plume_atlas\"") and fx_src.contains("\"plume_fields\""),
		"fx.gd binds the drive burn atlas, not lw_trail_exhaust_torp, to the main plume")
	# 3. The throat is a card across the bore (aft-facing), deep in the bell, and its one-shot heat flipbook runs there
	#    and back instead of snapping from frame 15 to 0.
	_check(SH.SPRITE.contains("throat_card = throat_mode > 0.5;")
		and SH.SPRITE.contains("vp = VIEW_MATRIX * vec4(c + (t1 * q.x + t2 * q.y) * size, 1.0);")
		and SH.SPRITE.contains("float f_tri = fract(") and not SH.SPRITE.contains("float fi1 = mod(fi0 + 1.0, 16.0);"),
		"SH.SPRITE throat is an aft-facing card with a there-and-back heat flipbook (no wrap snap)")
	var specs := [
		{"pos": Vector3(-0.5, 0.0, -0.09), "extras": {"kind": "engine", "radius": 0.055, "shape": "circle",
			"width": 0.10, "height": 0.10, "aspect": 1.0, "recess": 0.026, "inner_r": 0.0275}},
	]
	var rec := _build_fixture_ship(world, fx, "v16_3904", "sunward", 14.5, specs)
	var s = rec["ship"]
	var lay: Dictionary = s._nozzle_layout[0]
	var nd: Vector3 = lay["d"]
	var depth := -((lay["throat_p"] as Vector3) - (lay["p"] as Vector3)).dot(nd)
	var recess := float(lay["recess"])
	var td := float(lay["throat_d"])
	_check(depth > recess * 0.7 and depth < recess and td < float(lay["r"]) * 1.5,
		"throat card sits near the bell floor (depth %.3f of recess %.3f) and inside the bore (d=%.3f, r=%.3f)"
		% [depth, recess, td, float(lay["r"])])
	fx.remove_ship("v16_3904")
	(rec["body"] as Node).free()
	# 4. The stern rows exist, so the bench can look into the bells like shot9 (cam_az swings it toward the stern).
	var raw := FileAccess.get_file_as_string("res://bench/look_moments.json")
	var parsed: Variant = JSON.parse_string(raw)
	var ids := {}
	if parsed is Dictionary:
		for row in (parsed as Dictionary).get("rows", []):
			if row is Dictionary and row.has("id"):
				ids[String(row["id"])] = row
	var stern_ok := true
	for id in ["t3904_V16_37_stern_parked", "t3904_V16_37_stern_cruise", "t3904_V17_37_stern_parked", "t3904_V17_37_stern_cruise"]:
		stern_ok = stern_ok and ids.has(id) and float((ids[id] as Dictionary).get("cam_az", 0.0)) > 30.0
	for fac in ["meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]:
		stern_ok = stern_ok and ids.has("t3904_%s_cruise" % FactionIds.stem(fac)) and ids.has("t3904_%s_stern_cruise" % FactionIds.stem(fac))
	var bench_src := FileAccess.get_file_as_string("res://bench/look_bench.gd")
	_check(stern_ok and bench_src.contains("cam.a = -PI / 2.0 - _cam_az"),
		"look_moments.json has the shot9 stern rows for V16_37 and V17_37 and one cruise ship per other faction")


func _check_exported_rcs_mouths_and_bob_lock(world: Node3D, fx: FX) -> void:
	# Codex Run 2 Blocker #1: export and consume exact modeled twin RCS mouth transforms in BOTH movement turns and recoil.
	# Fixture carries distinct V16 (r=0.20 on 14.5u hull) and V17 (r=0.22 + outward mount offset on 27u hull) mouth configs
	# in hp_rcs_* node-local glTF space (matching hardpoints.rcs_node_extras: -Z = +X bow, +Y = +Y up, +X = +Z starboard).
	const MOUTH_FIXTURE := "res://fx/test/fixtures/thruster_3140_rcs_mouths_hull.tscn"
	var m_root := Node3D.new()
	m_root.name = "V16_37_RcsMouthsFixture"
	var m_mesh := MeshInstance3D.new()
	var m_box := BoxMesh.new()
	m_box.size = Vector3(1.0, 0.25, 0.35)
	m_mesh.mesh = m_box
	m_root.add_child(m_mesh)
	m_mesh.owner = m_root
	var m_core := Node3D.new()
	m_core.name = "hp_core"
	m_root.add_child(m_core)
	m_core.owner = m_root
	for ei in 2:
		var eng := Node3D.new()
		eng.name = "hp_eng_%d" % ei
		eng.position = Vector3(-0.5, 0.0, -0.08 if ei == 0 else 0.08)
		eng.rotation_degrees = Vector3(0.0, 90.0, 0.0)
		eng.set_meta("extras", {"kind": "engine", "radius": 0.055, "shape": "circle", "recess": 0.026, "inner_r": 0.0275})
		m_root.add_child(eng)
		eng.owner = m_root
	# V16-style port bow pod (r=0.20 / 14.5u: bore half-sep 0.375*r/14.5, outward 1.02*r/14.5) and
	# V17-style stbd bow pod (r=0.22 + 0.028 mount offset on 14.5u scale: asymmetric, larger outward projection & bore sep).
	var v16_out: float = 0.20 * 1.02 / 14.5
	var v16_sep: float = 0.20 * 0.375 / 14.5
	var v17_out: float = (0.22 * 1.02 + 0.028) / 14.5
	var v17_sep: float = 0.22 * 0.375 / 14.5
	var rcs_mouth_specs := [
		# hp_rcs_* rotation_degrees (0, -90, 0) puts node -Z along +X bow, +Y up, +X along +Z starboard.
		["hp_rcs_0", Vector3(0.32, 0.02, -0.175), "P", [[-v16_out, -v16_sep, 0.0], [-v16_out, v16_sep, 0.0]], [-1.0, 0.0, 0.0], 0.20 * 0.25 / 14.5],
		["hp_rcs_1", Vector3(0.32, 0.02, 0.175), "S", [[v17_out, -v17_sep, -0.004], [v17_out, v17_sep, -0.004]], [0.8, 0.0, -0.6], 0.22 * 0.25 / 14.5],
		["hp_rcs_2", Vector3(-0.32, 0.02, -0.175), "P", [[-v16_out, -v16_sep, 0.0], [-v16_out, v16_sep, 0.0]], [-1.0, 0.0, 0.0], 0.20 * 0.25 / 14.5],
		["hp_rcs_3", Vector3(-0.32, 0.02, 0.175), "S", [[v17_out, -v17_sep, 0.003], [v17_out, v17_sep, 0.003]], [1.0, 0.0, 0.0], 0.22 * 0.25 / 14.5],
	]
	for rs in rcs_mouth_specs:
		var rcs_hp := Node3D.new()
		rcs_hp.name = str(rs[0])
		rcs_hp.position = rs[1]
		rcs_hp.rotation_degrees = Vector3(0.0, -90.0, 0.0)
		rcs_hp.set_meta("extras", {"kind": "rcs", "side": str(rs[2]), "mouths": rs[3], "mouth_dir": rs[4], "radius": float(rs[5])})
		m_root.add_child(rcs_hp)
		rcs_hp.owner = m_root
	var m_scene := PackedScene.new()
	m_scene.pack(m_root)
	m_root.free()
	m_scene.take_over_path(MOUTH_FIXTURE)
	var prev_manifest = SV._manifest
	SV._manifest = {"ships": {"V16_37": {"res": MOUTH_FIXTURE}}}
	var sv := SV.new()
	world.add_child(sv)
	sv.set_process(false)
	sv.campaign_map = true
	sv.setup({"id": "v16_mouths", "fac": "sunward", "cls": "Cruiser", "facing": 0}, Vector3(2.0, 0.0, -3.0))
	SV._manifest = prev_manifest
	var hp_rcs_1 := sv.hull.find_child("hp_rcs_1", true, false) as Node3D
	var hp_rcs_0 := sv.hull.find_child("hp_rcs_0", true, false) as Node3D
	_check(hp_rcs_0 != null and hp_rcs_1 != null, "Exported RCS mouth fixture mounts hp_rcs_0 and hp_rcs_1 under ShipView.hull")
	# Expected exact world positions of the two modeled mouths on starboard bow pod (hp_rcs_1, r=0.22 + 0.028 mount offset).
	var want_stbd_0: Vector3 = hp_rcs_1.global_transform * Vector3(v17_out, -v17_sep, -0.004)
	var want_stbd_1: Vector3 = hp_rcs_1.global_transform * Vector3(v17_out, v17_sep, -0.004)
	# Movement turn path (_puff): aim at starboard bow pod and verify exact exported mouth origins (distance < 1e-4).
	sv._puff(sv._jet_aim_in_view(Vector3(sv.L * 0.4, 0.2, sv.half_w)), Vector3(0, 0, 1), 1.0, Vector3(0, 0, 1))
	var move_worlds: Array = sv.last_puff_rcs.get("bore_worlds", [])
	var guessed_offs := SV.sunward_rcs_bore_offsets(Vector3(0, 0, 1), sv.L)
	var guessed_world0: Vector3 = hp_rcs_1.global_position + guessed_offs[0]
	var move_err0: float = (move_worlds[0] as Vector3).distance_to(want_stbd_0) if move_worlds.size() == 2 else 999.0
	var move_err1: float = (move_worlds[1] as Vector3).distance_to(want_stbd_1) if move_worlds.size() == 2 else 999.0
	var move_diff_from_guess: float = (move_worlds[0] as Vector3).distance_to(guessed_world0) if move_worlds.size() == 2 else 0.0
	_check(bool(sv.last_puff_rcs.get("from_mouths", false)) and move_worlds.size() == 2
		and move_err0 < 1e-4 and move_err1 < 1e-4 and move_diff_from_guess > 0.05,
		"Movement-turn RCS (_puff) emits at exact exported twin mouths (err=%.6f/%.6f, delta_vs_guess=%.4f)"
		% [move_err0, move_err1, move_diff_from_guess])
	# Also verify port bow pod (r=0.20, distinct from starboard r=0.22 + offset).
	var want_port_0: Vector3 = hp_rcs_0.global_transform * Vector3(-v16_out, -v16_sep, 0.0)
	var want_port_1: Vector3 = hp_rcs_0.global_transform * Vector3(-v16_out, v16_sep, 0.0)
	sv._puff(sv._jet_aim_in_view(Vector3(sv.L * 0.4, 0.2, -sv.half_w)), Vector3(0, 0, -1), 1.0, Vector3(0, 0, -1))
	var port_worlds: Array = sv.last_puff_rcs.get("bore_worlds", [])
	var port_err: float = maxf((port_worlds[0] as Vector3).distance_to(want_port_0), (port_worlds[1] as Vector3).distance_to(want_port_1)) if port_worlds.size() == 2 else 999.0
	var port_sep: float = (port_worlds[0] as Vector3).distance_to(port_worlds[1] as Vector3) if port_worlds.size() == 2 else 0.0
	var stbd_sep: float = want_stbd_0.distance_to(want_stbd_1)
	_check(port_err < 1e-4 and absf(stbd_sep - port_sep) > 0.01,
		"Distinct r=0.20 port vs r=0.22 stbd pods keep exact separate modeled mouth spacing (port_err=%.6f, port_sep=%.4f, stbd_sep=%.4f)"
		% [port_err, port_sep, stbd_sep])
	# Also verify stern modeled twin-bore pods on the 4-block fixture (both movement-turn and recoil fire strictly from exact stern mouths).
	var hp_rcs_2 := sv.hull.find_child("hp_rcs_2", true, false) as Node3D
	var hp_rcs_3 := sv.hull.find_child("hp_rcs_3", true, false) as Node3D
	var want_stern_port_0: Vector3 = hp_rcs_2.global_transform * Vector3(-v16_out, -v16_sep, 0.0)
	var want_stern_port_1: Vector3 = hp_rcs_2.global_transform * Vector3(-v16_out, v16_sep, 0.0)
	var want_stern_stbd_0: Vector3 = hp_rcs_3.global_transform * Vector3(v17_out, -v17_sep, 0.003)
	var want_stern_stbd_1: Vector3 = hp_rcs_3.global_transform * Vector3(v17_out, v17_sep, 0.003)
	sv._puff(sv._jet_aim_in_view(Vector3(-sv.L * 0.4, 0.2, -sv.half_w)), Vector3(0, 0, -1), 1.0, Vector3(0, 0, -1))
	var sp_worlds: Array = sv.last_puff_rcs.get("bore_worlds", [])
	var sp_err: float = maxf((sp_worlds[0] as Vector3).distance_to(want_stern_port_0), (sp_worlds[1] as Vector3).distance_to(want_stern_port_1)) if sp_worlds.size() == 2 else 999.0
	var sp_align: float = (sv.last_puff_rcs.get("dir", Vector3.ZERO) as Vector3).normalized().dot((sv.last_puff_rcs.get("mouth_dir", Vector3.ZERO) as Vector3).normalized())
	sv._puff(sv._jet_aim_in_view(Vector3(-sv.L * 0.4, 0.2, sv.half_w)), Vector3(0, 0, 1), 1.0, Vector3(0, 0, 1))
	var ss_worlds: Array = sv.last_puff_rcs.get("bore_worlds", [])
	var ss_err: float = maxf((ss_worlds[0] as Vector3).distance_to(want_stern_stbd_0), (ss_worlds[1] as Vector3).distance_to(want_stern_stbd_1)) if ss_worlds.size() == 2 else 999.0
	var ss_align: float = (sv.last_puff_rcs.get("dir", Vector3.ZERO) as Vector3).normalized().dot((sv.last_puff_rcs.get("mouth_dir", Vector3.ZERO) as Vector3).normalized())
	_check(bool(sv.last_puff_rcs.get("from_mouths", false)) and str(sv.last_puff_rcs.get("src", "")) == "hp"
		and sp_err < 1e-4 and ss_err < 1e-4 and sp_align > 0.9998 and ss_align > 0.9998
		and sv.puff_fallback_count == 0 and int(sv.attach.attach_counts.get("rcs", {}).get("ray", 0)) == 0,
		"4-block fresh export stern turn jets align within <1 deg of mouth_dir and exact mouths (sp_err=%.6f, ss_err=%.6f, align=%.5f/%.5f)"
		% [sp_err, ss_err, sp_align, ss_align])
	# Transverse-only stern mounts fire a matched lateral pair. The longitudinal axis itself still fails the bore gate.
	var pre_aft_emitted: int = sv.puff_emitted_count
	sv._aft_puffs(1.0)
	var cross_probe := sv.jet_bore_origins(sv._jet_aim_in_view(Vector3(-sv.L * 0.48, sv.half_h * 0.6, sv.half_w * 0.7)), Vector3(-1, 0, 0), Vector3(-1, 0, 0.2))
	var v17_bevel_hit := {"p": Vector3(-5.5, -0.76, 2.37), "mouths": [Vector3(-5.5, -0.72, 2.31), Vector3(-5.5, -0.80, 2.43)],
		"mouth_dir": Vector3(0.0, -0.854, 0.520).normalized(), "src": "hp"}
	var bevel_cross_dir := SV.sunward_rcs_emit_dir(v17_bevel_hit, Vector3(-1.0, 0.0, 0.2), false)
	var bevel_turn_dir := SV.sunward_rcs_emit_dir(v17_bevel_hit, Vector3(0.0, 0.0, 1.0), false)
	_check(sv.puff_emitted_count == pre_aft_emitted + 2 and cross_probe.size() == 2
		and sv.to_global(cross_probe[0]).distance_to(want_stern_stbd_0) < 1e-4
		and sv.to_global(cross_probe[1]).distance_to(want_stern_stbd_1) < 1e-4
		and (sv.last_puff_rcs["dir"] as Vector3).dot(Vector3.FORWARD) > 0.9998
		and bevel_cross_dir == Vector3.ZERO
		and bevel_turn_dir.dot((v17_bevel_hit["mouth_dir"] as Vector3).normalized()) > 0.9998
		and sv.puff_fallback_count == 0,
		"Aft jets use both lateral stern pods with 0 cross-bore fire while turns lock to mouth_dir")
	# Recoil path (fx_ship._rcs -> _emit_sunward_recoil_rcs): attach FX ship to sv and trigger recoil RCS on bow + stern pods.
	var mesh_list: Array = []
	for m in sv.meshes:
		mesh_list.append(m)
	fx.add_ship("v16_mouths_fx", sv, {"faction": "sunward", "cls": "Cruiser", "size": 1.0,
		"meshes": mesh_list, "cut_on_arrival": false})
	var fs = fx.ships["v16_mouths_fx"]
	var hit_stbd: Dictionary = fs.hull.jet(Vector3(sv.L * 0.4, 0.2, sv.half_w), fs.hull.c, Vector3(0, 0, 1), Vector3(0, 0, 1))
	var wp_stbd: Vector3 = fs.to_world(hit_stbd["p"] as Vector3)
	var wd_stbd: Vector3 = fs.dir_world(Vector3(0, 0, 1))
	var emitted_ok: bool = fs._emit_sunward_recoil_rcs(fx, hit_stbd, Vector3(0, 0, 1), wp_stbd, wd_stbd, 0.85)
	var rec_err0 := 999.0
	var rec_err1 := 999.0
	var rec_align: float = (fs.last_recoil_rcs.get("d", Vector3.ZERO) as Vector3).normalized().dot((fs.last_recoil_rcs.get("mouth_dir", Vector3.ZERO) as Vector3).normalized())
	if fs._recoil_jets.size() == 2:
		var rmi0 := fs._recoil_jets[0]["n"] as Node3D
		var rmi1 := fs._recoil_jets[1]["n"] as Node3D
		rec_err0 = rmi0.global_position.distance_to(want_stbd_0)
		rec_err1 = rmi1.global_position.distance_to(want_stbd_1)
	_check(emitted_ok and bool(fs.last_recoil_rcs.get("from_mouths", false)) and fs._recoil_jets.size() == 2
		and rec_err0 < 1e-4 and rec_err1 < 1e-4 and rec_align > 0.9998,
		"Recoil RCS (_emit_sunward_recoil_rcs) spawns at exact mouths within <1 deg of mouth_dir (err=%.6f/%.6f, align=%.5f)"
		% [rec_err0, rec_err1, rec_align])
	# Cross-bore recoil request (longitudinal against transverse stern mount) MUST return false and emit 0 jets.
	var pre_cross_rec: int = fs._recoil_jets.size()
	var cross_rec_ok: bool = fs._emit_sunward_recoil_rcs(fx, v17_bevel_hit, Vector3(-1.0, 0.0, 0.2), wp_stbd, wd_stbd, 0.85)
	_check(not cross_rec_ok and fs._recoil_jets.size() == pre_cross_rec and fs.recoil_rcs_fallback_count == 0,
		"Cross-bore recoil request against V17 transverse bevel mount returns false and emits 0 jets")
	# Also verify full fs._rcs(fx) across yaw + lateral slide recoil uses exported bow & stern mouths aligned within <1 deg.
	fs._rv = Vector3(0.0, 0.09, 0.0)
	fs._pv = Vector3(0.0, 0.0, 2.0)
	fs._rcs_next = -1.0
	fs._rcs(fx)
	fs._rv = Vector3(0.0, -0.09, 0.0)
	fs._pv = Vector3(0.0, 0.0, -2.0)
	fs._rcs_next = -1.0
	fs._rcs(fx)
	var all_rec_aligned := true
	for rj in fs._recoil_jets:
		var rd := (rj["d"] as Vector3).normalized()
		# Every emitted recoil jet must align with one of the fixture's exported mouth_dirs (< 1 deg).
		var best_dot := 0.0
		for pt in fs.hull.points.get("rcs", []):
			if pt.has("mouth_dir"):
				best_dot = maxf(best_dot, rd.dot((pt["mouth_dir"] as Vector3).normalized()))
		all_rec_aligned = all_rec_aligned and best_dot > 0.9998
	_check(bool(fs.last_recoil_rcs.get("from_mouths", false)) and fs.recoil_rcs_fallback_count == 0
		and int(fs.hull.attach_counts.get("rcs", {}).get("ray", 0)) == 0
		and fs._recoil_jets.size() == 10 and all_rec_aligned,
		"Full 4-block fx_ship._rcs(fx) routes yaw+slide recoil strictly along exported mouth_dir (jets=%d, aligned=%s, fallback=%d, ray=%d)"
		% [fs._recoil_jets.size(), all_rec_aligned, fs.recoil_rcs_fallback_count, int(fs.hull.attach_counts.get("rcs", {}).get("ray", 0))])
	fx.remove_ship("v16_mouths_fx")

	# Codex Run 3 Blocker: 2-forward-block-only fresh export (V17's earlier 2-bow-only layout) must NEVER fire guessed
	# bare-plating (from_mouths=false / source=ray) jets on turns or yaw/slide recoil when stern blocks are absent.
	const BOW_ONLY_FIXTURE := "res://fx/test/fixtures/thruster_3140_bow_only_hull.tscn"
	var b_root := Node3D.new()
	b_root.name = "V17_37_BowOnlyFixture"
	var b_mesh := MeshInstance3D.new()
	b_mesh.mesh = m_box
	b_root.add_child(b_mesh)
	b_mesh.owner = b_root
	var b_core := Node3D.new()
	b_core.name = "hp_core"
	b_root.add_child(b_core)
	b_core.owner = b_root
	for rs in rcs_mouth_specs.slice(0, 2):
		var rcs_hp := Node3D.new()
		rcs_hp.name = str(rs[0])
		rcs_hp.position = rs[1]
		rcs_hp.rotation_degrees = Vector3(0.0, -90.0, 0.0)
		rcs_hp.set_meta("extras", {"kind": "rcs", "side": str(rs[2]), "mouths": rs[3], "mouth_dir": rs[4], "radius": float(rs[5])})
		b_root.add_child(rcs_hp)
		rcs_hp.owner = b_root
	var b_scene := PackedScene.new()
	b_scene.pack(b_root)
	b_root.free()
	b_scene.take_over_path(BOW_ONLY_FIXTURE)
	var prev_manifest2 = SV._manifest
	SV._manifest = {"ships": {"V17_37": {"res": BOW_ONLY_FIXTURE}}}
	var sv_bow := SV.new()
	world.add_child(sv_bow)
	sv_bow.set_process(false)
	sv_bow.setup({"id": "v17_bow_only", "fac": "sunward", "cls": "Battleship", "facing": 0}, Vector3.ZERO)
	SV._manifest = prev_manifest2
	# Run both positive and negative couple turns plus lateral/aft pushes on the 2-bow-only fresh export.
	sv_bow._couple_puffs(1.0, 1.0)
	sv_bow._couple_puffs(-1.0, 1.0)
	sv_bow._side_puffs(1.0, 1.0)
	sv_bow._aft_puffs(1.0)
	var stern_probe := sv_bow.jet_bore_origins(sv_bow._jet_aim_in_view(Vector3(-sv_bow.L * 0.4, 0.2, sv_bow.half_w)), Vector3(0, 0, 1))
	var bow_rcs_counts: Dictionary = sv_bow.attach.attach_counts.get("rcs", {}) if sv_bow.attach != null else {}
	_check(sv_bow.attach != null and sv_bow.attach.rcs_mouths_authored
		and sv_bow.puff_emitted_count == 7 and sv_bow.puff_fallback_count == 0
		and bool(sv_bow.last_puff_rcs.get("from_mouths", false))
		and int(bow_rcs_counts.get("ray", 0)) == 0 and int(bow_rcs_counts.get("skip", 0)) == 0
		and stern_probe.size() == 2 and stern_probe[0].x > 0.0,
		"2-bow-only fresh export emits zero bare-plating/guessed turn jets (emitted=%d, fallback=%d, ray=%d, skip=%d)"
		% [sv_bow.puff_emitted_count, sv_bow.puff_fallback_count, int(bow_rcs_counts.get("ray", 0)), int(bow_rcs_counts.get("skip", 0))])
	var bow_meshes: Array = []
	for m in sv_bow.meshes:
		bow_meshes.append(m)
	fx.add_ship("v17_bow_only_fx", sv_bow, {"faction": "sunward", "cls": "Battleship", "size": 1.0,
		"meshes": bow_meshes, "cut_on_arrival": false})
	var fs_bow = fx.ships["v17_bow_only_fx"]
	# Drive yaw + slide recoil that requests aft corners as well as bow corners.
	for spin_v in [Vector3(0.0, 0.12, 0.0), Vector3(0.0, -0.12, 0.0), Vector3(0.08, 0.0, 0.0)]:
		for slide_v in [Vector3(0.0, 0.0, 2.5), Vector3(0.0, 0.0, -2.5)]:
			fs_bow._rv = spin_v
			fs_bow._pv = slide_v
			fs_bow._rcs_next = -1.0
			fs_bow._rcs(fx)
	var fs_bow_counts: Dictionary = fs_bow.hull.attach_counts.get("rcs", {})
	_check(fs_bow.hull.rcs_mouths_authored and fs_bow.recoil_rcs_count > 0
		and fs_bow.recoil_rcs_fallback_count == 0
		and bool(fs_bow.last_recoil_rcs.get("from_mouths", false))
		and int(fs_bow_counts.get("ray", 0)) == 0,
		"2-bow-only fresh export recoil emits strictly from modeled bow mouths with zero bare-plating rays (events=%d, fallback=%d, ray=%d)"
		% [fs_bow.recoil_rcs_count, fs_bow.recoil_rcs_fallback_count, int(fs_bow_counts.get("ray", 0))])
	fx.remove_ship("v17_bow_only_fx")
	sv_bow.free()

	# Codex Run 5 Blocker: a fresh export carrying extras.mouths with missing or zero-length mouth_dir must skip cleanly
	# across hull.jet(), sunward_rcs_emit_dir(), _puff(), and _emit_sunward_recoil_rcs() (0 jets, 0 fallback, 0 ray).
	const MOUTHS_NO_DIR_FIXTURE := "res://fx/test/fixtures/thruster_3140_mouths_no_dir_hull.tscn"
	var nd_root := Node3D.new()
	nd_root.name = "V17_37_MouthsNoDirFixture"
	var nd_mesh := MeshInstance3D.new()
	nd_mesh.mesh = m_box
	nd_root.add_child(nd_mesh)
	nd_mesh.owner = nd_root
	var nd_core := Node3D.new()
	nd_core.name = "hp_core"
	nd_root.add_child(nd_core)
	nd_core.owner = nd_root
	for rs in rcs_mouth_specs:
		var rcs_hp := Node3D.new()
		rcs_hp.name = str(rs[0])
		rcs_hp.position = rs[1]
		rcs_hp.rotation_degrees = Vector3(0.0, -90.0, 0.0)
		# Strip mouth_dir intentionally to verify incomplete fresh mounts never bypass the direction gate.
		rcs_hp.set_meta("extras", {"kind": "rcs", "side": str(rs[2]), "mouths": rs[3], "radius": float(rs[5])})
		nd_root.add_child(rcs_hp)
		rcs_hp.owner = nd_root
	var nd_scene := PackedScene.new()
	nd_scene.pack(nd_root)
	nd_root.free()
	nd_scene.take_over_path(MOUTHS_NO_DIR_FIXTURE)
	var prev_manifest3 = SV._manifest
	SV._manifest = {"ships": {"V17_37": {"res": MOUTHS_NO_DIR_FIXTURE}}}
	var sv_nd := SV.new()
	world.add_child(sv_nd)
	sv_nd.set_process(false)
	sv_nd.setup({"id": "v17_mouths_no_dir", "fac": "sunward", "cls": "Battleship", "facing": 0}, Vector3.ZERO)
	SV._manifest = prev_manifest3
	var mouths_only_hit := {"p": Vector3(0.32, 0.02, 0.175), "mouths": [Vector3(0.306, 0.02, 0.210), Vector3(0.334, 0.02, 0.210)], "src": "hp"}
	var zero_mdir_hit := {"p": Vector3(0.32, 0.02, 0.175), "mouths": [Vector3(0.306, 0.02, 0.210), Vector3(0.334, 0.02, 0.210)], "mouth_dir": Vector3.ZERO, "src": "hp"}
	var nd_dir_allow := SV.sunward_rcs_emit_dir(mouths_only_hit, Vector3(0, 0, 1), true)
	var nd_dir_strict := SV.sunward_rcs_emit_dir(mouths_only_hit, Vector3(0, 0, 1), false)
	var zd_dir_allow := SV.sunward_rcs_emit_dir(zero_mdir_hit, Vector3(0, 0, 1), true)
	var nd_attach = sv_nd._attach_hull()
	var nd_jet_hit: Dictionary = nd_attach.jet(Vector3(sv_nd.L * 0.4, 0.2, sv_nd.half_w), nd_attach.core, Vector3(0, 0, 1), Vector3(0, 0, 1)) if nd_attach != null else {"err": true}
	var nd_jet_hit_3arg: Dictionary = nd_attach.jet(Vector3(sv_nd.L * 0.4, 0.2, sv_nd.half_w), nd_attach.core, Vector3(0, 0, 1)) if nd_attach != null else {"err": true}
	sv_nd._couple_puffs(1.0, 1.0)
	sv_nd._puff(sv_nd._jet_aim_in_view(Vector3(sv_nd.L * 0.4, 0.2, sv_nd.half_w)), Vector3(0, 0, 1), 1.0, Vector3(0, 0, 1))
	sv_nd._aft_puffs(1.0)
	var nd_probe := sv_nd.jet_bore_origins(sv_nd._jet_aim_in_view(Vector3(sv_nd.L * 0.4, 0.2, sv_nd.half_w)), Vector3(0, 0, 1), Vector3(0, 0, 1))
	var nd_rcs_counts: Dictionary = sv_nd.attach.attach_counts.get("rcs", {}) if sv_nd.attach != null else {}
	_check(sv_nd.attach != null and sv_nd.attach.rcs_mouths_authored
		and nd_dir_allow == Vector3.ZERO and nd_dir_strict == Vector3.ZERO and zd_dir_allow == Vector3.ZERO
		and nd_jet_hit.is_empty() and nd_jet_hit_3arg.is_empty() and nd_probe.is_empty()
		and sv_nd.puff_emitted_count == 0 and sv_nd.puff_fallback_count == 0
		and int(nd_rcs_counts.get("ray", 0)) == 0 and int(nd_rcs_counts.get("skip", 0)) >= 4,
		"Mouths-only fresh export (missing/zero mouth_dir) skips hull.jet(), sunward_rcs_emit_dir(), and _puff() with 0 jets and 0 fallback")
	var nd_meshes: Array = []
	for m in sv_nd.meshes:
		nd_meshes.append(m)
	fx.add_ship("v17_nd_fx", sv_nd, {"faction": "sunward", "cls": "Battleship", "size": 1.0,
		"meshes": nd_meshes, "cut_on_arrival": false})
	var fs_nd = fx.ships["v17_nd_fx"]
	var nd_rec_direct: bool = fs_nd._emit_sunward_recoil_rcs(fx, mouths_only_hit, Vector3(0, 0, 1), Vector3.ZERO, Vector3(0, 0, 1), 0.85)
	var zd_rec_direct: bool = fs_nd._emit_sunward_recoil_rcs(fx, zero_mdir_hit, Vector3(0, 0, 1), Vector3.ZERO, Vector3(0, 0, 1), 0.85)
	fs_nd._rv = Vector3(0.0, 0.12, 0.0)
	fs_nd._pv = Vector3(0.0, 0.0, 2.5)
	fs_nd._rcs_next = -1.0
	fs_nd._rcs(fx)
	var fs_nd_counts: Dictionary = fs_nd.hull.attach_counts.get("rcs", {})
	_check(not nd_rec_direct and not zd_rec_direct
		and fs_nd._recoil_jets.is_empty() and fs_nd.recoil_rcs_count == 0
		and fs_nd.recoil_rcs_fallback_count == 0 and int(fs_nd_counts.get("ray", 0)) == 0,
		"Mouths-only fresh export skips _emit_sunward_recoil_rcs() and _rcs(fx) with 0 jets and 0 fallback")
	fx.remove_ship("v17_nd_fx")
	sv_nd.free()

	# Codex Run 6 Blocker: malformed modern exports (string mouth_dir, boolean mouth_dir, string mouths) must STILL set
	# rcs_mouths_authored = true and emit 0 movement/recoil jets, 0 fallback, and 0 ray hits (never degrade to legacy).
	var bad_type_cases: Array = [
		["str_mdir", func(rs: Array) -> Dictionary: return {"kind": "rcs", "side": str(rs[2]), "mouths": rs[3], "mouth_dir": ["1.0", 0.0, 0.0], "radius": float(rs[5])}],
		["bool_mdir", func(rs: Array) -> Dictionary: return {"kind": "rcs", "side": str(rs[2]), "mouths": rs[3], "mouth_dir": [true, false, false], "radius": float(rs[5])}],
		["str_mouths", func(rs: Array) -> Dictionary: return {"kind": "rcs", "side": str(rs[2]), "mouths": [["0.035", "-0.014", "0.0"], ["0.035", "0.014", "0.0"]], "mouth_dir": rs[4], "radius": float(rs[5])}],
	]
	for bc in bad_type_cases:
		var cname: String = str(bc[0])
		var make_ex: Callable = bc[1] as Callable
		var fix_path := "res://fx/test/fixtures/thruster_3140_bad_%s_hull.tscn" % cname
		var bad_root := Node3D.new()
		bad_root.name = "V17_37_Bad_%s" % cname
		var bad_mesh := MeshInstance3D.new()
		bad_mesh.mesh = m_box
		bad_root.add_child(bad_mesh)
		bad_mesh.owner = bad_root
		var bad_core := Node3D.new()
		bad_core.name = "hp_core"
		bad_root.add_child(bad_core)
		bad_core.owner = bad_root
		for rs in rcs_mouth_specs:
			var rcs_hp := Node3D.new()
			rcs_hp.name = str(rs[0])
			rcs_hp.position = rs[1]
			rcs_hp.rotation_degrees = Vector3(0.0, -90.0, 0.0)
			rcs_hp.set_meta("extras", make_ex.call(rs))
			bad_root.add_child(rcs_hp)
			rcs_hp.owner = bad_root
		var bad_scene := PackedScene.new()
		bad_scene.pack(bad_root)
		bad_root.free()
		bad_scene.take_over_path(fix_path)
		var prev_manifest_b = SV._manifest
		SV._manifest = {"ships": {"V17_37": {"res": fix_path}}}
		var sv_bad := SV.new()
		world.add_child(sv_bad)
		sv_bad.set_process(false)
		sv_bad.setup({"id": "v17_bad_" + cname, "fac": "sunward", "cls": "Battleship", "facing": 0}, Vector3.ZERO)
		SV._manifest = prev_manifest_b
		var bad_attach = sv_bad._attach_hull()
		var bad_hit: Dictionary = bad_attach.jet(Vector3(sv_bad.L * 0.4, 0.2, sv_bad.half_w), bad_attach.core, Vector3(0, 0, 1), Vector3(0, 0, 1)) if bad_attach != null else {"err": true}
		sv_bad._couple_puffs(1.0, 1.0)
		sv_bad._puff(sv_bad._jet_aim_in_view(Vector3(sv_bad.L * 0.4, 0.2, sv_bad.half_w)), Vector3(0, 0, 1), 1.0, Vector3(0, 0, 1))
		sv_bad._aft_puffs(1.0)
		var bad_probe := sv_bad.jet_bore_origins(sv_bad._jet_aim_in_view(Vector3(sv_bad.L * 0.4, 0.2, sv_bad.half_w)), Vector3(0, 0, 1), Vector3(0, 0, 1))
		var sv_bad_authored: bool = sv_bad.attach != null and sv_bad.attach.rcs_mouths_authored
		var sv_bad_rcs: Dictionary = (sv_bad.attach.attach_counts.get("rcs", {}) as Dictionary).duplicate() if sv_bad.attach != null else {}
		var bad_meshes: Array = []
		for m in sv_bad.meshes:
			bad_meshes.append(m)
		var fx_id := "v17_bad_fx_" + cname
		fx.add_ship(fx_id, sv_bad, {"faction": "sunward", "cls": "Battleship", "size": 1.0,
			"meshes": bad_meshes, "cut_on_arrival": false})
		var fs_bad = fx.ships[fx_id]
		fs_bad._rv = Vector3(0.0, 0.12, 0.0)
		fs_bad._pv = Vector3(0.0, 0.0, 2.5)
		fs_bad._rcs_next = -1.0
		fs_bad._rcs(fx)
		var fs_bad_rcs: Dictionary = fs_bad.hull.attach_counts.get("rcs", {})
		_check(sv_bad_authored and fs_bad.hull.rcs_mouths_authored
			and bad_hit.is_empty() and bad_probe.is_empty()
			and sv_bad.puff_emitted_count == 0 and sv_bad.puff_fallback_count == 0
			and int(sv_bad_rcs.get("ray", 0)) == 0 and int(sv_bad_rcs.get("skip", 0)) >= 4
			and fs_bad._recoil_jets.is_empty() and fs_bad.recoil_rcs_count == 0
			and fs_bad.recoil_rcs_fallback_count == 0 and int(fs_bad_rcs.get("ray", 0)) == 0
			and int(fs_bad_rcs.get("skip", 0)) >= 2,
			"Malformed %s fresh export sets rcs_mouths_authored=true and emits 0 movement/recoil jets, 0 fallback, 0 ray (sv_skip=%d, fs_skip=%d)"
			% [cname, int(sv_bad_rcs.get("skip", 0)), int(fs_bad_rcs.get("skip", 0))])
		fx.remove_ship(fx_id)
		sv_bad.free()

	# Codex Run 2 Blocker #2: parked Sunward campaign-map nozzle glows stay locked to hp_eng* across 60+ bobbing frames.
	sv.fx_engines = false
	sv.set_fallback_drive(0.0)
	sv.calm = false
	sv.bob_seed = 0.7
	var eng0 := sv.hull.find_child("hp_eng_0", true, false) as Node3D
	var eng1 := sv.hull.find_child("hp_eng_1", true, false) as Node3D
	var g0 := sv.nozzle_glows[0] as Sprite3D
	var g1 := sv.nozzle_glows[1] as Sprite3D
	var base_off0: Vector3 = g0.global_position - eng0.global_position
	var base_off1: Vector3 = g1.global_position - eng1.global_position
	var hull_start: Vector3 = sv.hull.position
	var max_bob := 0.0
	var max_drift := 0.0
	for _f in 75:
		sv._process(1.0 / 60.0)
		max_bob = maxf(max_bob, sv.hull.position.distance_to(hull_start))
		max_drift = maxf(max_drift, (g0.global_position - eng0.global_position).distance_to(base_off0))
		max_drift = maxf(max_drift, (g1.global_position - eng1.global_position).distance_to(base_off1))
	_check(max_bob > 0.01 and max_drift < 1e-4
		and base_off0.dot((-eng0.global_transform.basis.z).normalized()) < -0.01,
		"Parked Sunward campaign-map nozzle_glows stay locked to hp_eng across 75 bob frames (bob=%.4f, drift=%.6f)"
		% [max_bob, max_drift])
	sv.free()


func _build_minimal_rcs_glb(rcs_nodes: Array) -> PackedByteArray:
	var verts := PackedFloat32Array([
		-0.5, -0.1, -0.175,  0.5, -0.1, -0.175,  0.5,  0.1, -0.175, -0.5,  0.1, -0.175,
		-0.5, -0.1,  0.175,  0.5, -0.1,  0.175,  0.5,  0.1,  0.175, -0.5,  0.1,  0.175,
	])
	var idx_vals := [
		0, 1, 2, 0, 2, 3,  4, 6, 5, 4, 7, 6,
		0, 4, 5, 0, 5, 1,  3, 2, 6, 3, 6, 7,
		0, 3, 7, 0, 7, 4,  1, 5, 6, 1, 6, 2,
	]
	var bin := verts.to_byte_array()
	var idx_offset: int = bin.size()
	for iv in idx_vals:
		bin.append(int(iv) & 0xFF)
		bin.append((int(iv) >> 8) & 0xFF)
	while bin.size() % 4 != 0:
		bin.append(0)
	var nodes: Array = [
		{"name": "V17_37", "mesh": 0, "children": [1]},
		{"name": "hp_core", "extras": {"kind": "core"}},
	]
	for rn in rcs_nodes:
		(nodes[0]["children"] as Array).append(nodes.size())
		nodes.append(rn)
	var gltf := {
		"asset": {"version": "2.0"},
		"scene": 0,
		"scenes": [{"nodes": [0]}],
		"nodes": nodes,
		"meshes": [{"name": "hull_box", "primitives": [{"attributes": {"POSITION": 0}, "indices": 1}]}],
		"buffers": [{"byteLength": bin.size()}],
		"bufferViews": [
			{"buffer": 0, "byteOffset": 0, "byteLength": idx_offset, "target": 34962},
			{"buffer": 0, "byteOffset": idx_offset, "byteLength": idx_vals.size() * 2, "target": 34963},
		],
		"accessors": [
			{"bufferView": 0, "componentType": 5126, "count": 8, "type": "VEC3",
				"min": [-0.5, -0.1, -0.175], "max": [0.5, 0.1, 0.175]},
			{"bufferView": 1, "componentType": 5123, "count": idx_vals.size(), "type": "SCALAR"},
		],
	}
	var json_str := JSON.stringify(gltf).replace("\"__RAW_1E39__\"", "1e39")
	var json_bytes := json_str.to_utf8_buffer()
	while json_bytes.size() % 4 != 0:
		json_bytes.append(0x20)
	var total_len: int = 12 + 8 + json_bytes.size() + 8 + bin.size()
	var out := PackedByteArray()
	out.resize(12 + 8)
	out.encode_u32(0, 0x46546C67)
	out.encode_u32(4, 2)
	out.encode_u32(8, total_len)
	out.encode_u32(12, json_bytes.size())
	out.encode_u32(16, 0x4E4F534A)
	out.append_array(json_bytes)
	var bin_hdr := PackedByteArray()
	bin_hdr.resize(8)
	bin_hdr.encode_u32(0, bin.size())
	bin_hdr.encode_u32(4, 0x004E4942)
	out.append_array(bin_hdr)
	out.append_array(bin)
	return out


func _check_actual_glb_rcs_regressions(world: Node3D, fx: FX) -> void:
	# Codex Run 7 Blockers #1 & #2: actual GLB import via GLTFDocument (preserving real node transforms and glTF extras).
	var q_y_neg90 := [0.0, -0.7071068, 0.0, 0.7071068]
	var glb_cases: Array = [
		[
			"zero_scale_y",
			[
				{"name": "hp_rcs_0", "translation": [0.32, 0.02, -0.175], "rotation": q_y_neg90, "scale": [1.0, 0.0, 1.0],
					"extras": {"kind": "rcs", "side": "P", "radius": 0.0038,
						"mouths": [[-0.035, -0.014, 0.0], [-0.035, 0.014, 0.0]], "mouth_dir": [-1.0, 0.0, 0.0]}},
				{"name": "hp_rcs_1", "translation": [0.32, 0.02, 0.175], "rotation": q_y_neg90, "scale": [1.0, 0.0, 1.0],
					"extras": {"kind": "rcs", "side": "S", "radius": 0.0042,
						"mouths": [[0.042, -0.016, 0.0], [0.042, 0.016, 0.0]], "mouth_dir": [1.0, 0.0, 0.0]}},
			],
		],
		[
			"mouth_1e39",
			[
				{"name": "hp_rcs_0", "translation": [0.32, 0.02, -0.175], "rotation": q_y_neg90,
					"extras": {"kind": "rcs", "side": "P", "radius": 0.0038,
						"mouths": [["__RAW_1E39__", -0.014, 0.0], [-0.035, 0.014, 0.0]], "mouth_dir": [-1.0, 0.0, 0.0]}},
				{"name": "hp_rcs_1", "translation": [0.32, 0.02, 0.175], "rotation": q_y_neg90,
					"extras": {"kind": "rcs", "side": "S", "radius": 0.0042,
						"mouths": [["__RAW_1E39__", -0.016, 0.0], [0.042, 0.016, 0.0]], "mouth_dir": [1.0, 0.0, 0.0]}},
			],
		],
		[
			"extreme_scale_45deg",
			[
				{"name": "hp_rcs_0", "translation": [0.32, 0.02, -0.175], "rotation": q_y_neg90, "scale": [1.0e20, 1.0, 1.0e20],
					"extras": {"kind": "rcs", "side": "P", "radius": 0.0038,
						"mouths": [[-2.52e18, 0.0, 2.52e18], [-2.52e18, 0.014, 2.52e18]], "mouth_dir": [-1.0, 0.0, 0.0]}},
				{"name": "hp_rcs_1", "translation": [0.32, 0.02, 0.175], "rotation": q_y_neg90, "scale": [1.0e20, 1.0, 1.0e20],
					"extras": {"kind": "rcs", "side": "S", "radius": 0.0042,
						"mouths": [[2.52e18, 0.0, 2.52e18], [2.52e18, 0.016, 2.52e18]], "mouth_dir": [1.0, 0.0, 0.0]}},
			],
		],
	]
	for gc in glb_cases:
		var cname: String = str(gc[0])
		var rcs_nodes: Array = gc[1] as Array
		var glb_bytes := _build_minimal_rcs_glb(rcs_nodes)
		var doc := GLTFDocument.new()
		var st := GLTFState.new()
		var rc := doc.append_from_buffer(glb_bytes, "res://", st)
		var imported := doc.generate_scene(st) as Node3D if rc == OK else null
		var hp0 := imported.find_child("hp_rcs_0", true, false) as Node3D if imported != null else null
		var imported_ok := rc == OK and imported != null and hp0 != null and hp0.has_meta("extras")
		if cname == "zero_scale_y" and hp0 != null:
			imported_ok = imported_ok and absf(hp0.scale.y) < 1e-6
		_check(imported_ok, "Actual GLB (%s) imports via GLTFDocument with hp_rcs_0 extras preserved" % cname)
		if not imported_ok:
			if imported != null:
				imported.free()
			continue
		var pack_path := "res://fx/test/fixtures/thruster_3140_glb_%s.tscn" % cname
		var packed := PackedScene.new()
		packed.pack(imported)
		imported.free()
		packed.take_over_path(pack_path)
		var prev_manifest = SV._manifest
		SV._manifest = {"ships": {"V17_37": {"res": pack_path}}}
		var sv_g := SV.new()
		world.add_child(sv_g)
		sv_g.set_process(false)
		sv_g.setup({"id": "v17_glb_" + cname, "fac": "sunward", "cls": "Battleship", "facing": 0}, Vector3.ZERO)
		SV._manifest = prev_manifest
		if cname == "extreme_scale_45deg":
			sv_g.rotation.y = PI * 0.25
		var g_attach = sv_g._attach_hull()
		var g_hit: Dictionary = g_attach.jet(Vector3(sv_g.L * 0.4, 0.2, sv_g.half_w), g_attach.core, Vector3(0, 0, 1), Vector3(0, 0, 1)) if g_attach != null else {"err": true}
		sv_g._couple_puffs(1.0, 1.0)
		sv_g._couple_puffs(-1.0, 1.0)
		sv_g._puff(sv_g._jet_aim_in_view(Vector3(sv_g.L * 0.4, 0.2, sv_g.half_w)), Vector3(0, 0, 1), 1.0, Vector3(0, 0, 1))
		sv_g._aft_puffs(1.0)
		var g_probe := sv_g.jet_bore_origins(sv_g._jet_aim_in_view(Vector3(sv_g.L * 0.4, 0.2, sv_g.half_w)), Vector3(0, 0, 1), Vector3(0, 0, 1))
		var sv_authored: bool = sv_g.attach != null and sv_g.attach.rcs_mouths_authored
		var sv_rcs: Dictionary = (sv_g.attach.attach_counts.get("rcs", {}) as Dictionary).duplicate() if sv_g.attach != null else {}
		var g_meshes: Array = []
		for m in sv_g.meshes:
			g_meshes.append(m)
		var fx_id := "v17_glb_fx_" + cname
		fx.add_ship(fx_id, sv_g, {"faction": "sunward", "cls": "Battleship", "size": 1.0,
			"meshes": g_meshes, "cut_on_arrival": false})
		var fs_g = fx.ships[fx_id]
		for spin_v in [Vector3(0.0, 0.12, 0.0), Vector3(0.0, -0.12, 0.0)]:
			for slide_v in [Vector3(0.0, 0.0, 2.5), Vector3(0.0, 0.0, -2.5)]:
				fs_g._rv = spin_v
				fs_g._pv = slide_v
				fs_g._rcs_next = -1.0
				fs_g._rcs(fx)
		var fs_rcs: Dictionary = fs_g.hull.attach_counts.get("rcs", {})
		var all_origins_finite := true
		for bw in sv_g.last_puff_rcs.get("bore_worlds", []):
			if not (bw is Vector3) or not (bw as Vector3).is_finite():
				all_origins_finite = false
		for rj in fs_g._recoil_jets:
			var rp: Variant = rj.get("p")
			if not (rp is Vector3) or not (rp as Vector3).is_finite():
				all_origins_finite = false
		_check(sv_authored and fs_g.hull.rcs_mouths_authored
			and g_hit.is_empty() and g_probe.is_empty() and all_origins_finite
			and sv_g.jet_count == 0 and sv_g.puff_emitted_count == 0 and sv_g.puff_fallback_count == 0
			and int(sv_rcs.get("ray", 0)) == 0 and int(sv_rcs.get("skip", 0)) >= 6
			and fs_g._recoil_jets.is_empty() and fs_g.recoil_rcs_count == 0
			and fs_g.recoil_rcs_fallback_count == 0 and int(fs_rcs.get("ray", 0)) == 0
			and int(fs_rcs.get("skip", 0)) >= 4,
			"Actual GLB (%s) keeps rcs_mouths_authored=true and emits 0 fallback/non-finite movement or recoil jets (sv_skip=%d, fs_skip=%d)"
			% [cname, int(sv_rcs.get("skip", 0)), int(fs_rcs.get("skip", 0))])
		fx.remove_ship(fx_id)
		sv_g.free()

	# Artoo Run 8 Blocker: extreme local mouth (~2.52e38 on X and Z) is finite locally yet overflows to INF under
	# 45 deg world yaw rotation (to_global(motion * origin) / ship_xf * origin). Verify BOTH ship_view.gd movement
	# (_puff / jet_bore_origins / _puffs_step) AND fx_ship.gd recoil (_emit_sunward_recoil_rcs / _step_recoil_jets)
	# emit 0 non-finite jets, retire overflowing live jets cleanly, keep valid jets untouched, and never fall back.
	var q_y_neg90_ok := [0.0, -0.7071068, 0.0, 0.7071068]
	var valid_glb := _build_minimal_rcs_glb([
		{"name": "hp_rcs_0", "translation": [0.32, 0.02, -0.175], "rotation": q_y_neg90_ok,
			"extras": {"kind": "rcs", "side": "P", "radius": 0.0038,
				"mouths": [[-0.035, -0.014, 0.0], [-0.035, 0.014, 0.0]], "mouth_dir": [-1.0, 0.0, 0.0]}},
		{"name": "hp_rcs_1", "translation": [0.32, 0.02, 0.175], "rotation": q_y_neg90_ok,
			"extras": {"kind": "rcs", "side": "S", "radius": 0.0042,
				"mouths": [[0.042, -0.016, 0.0], [0.042, 0.016, 0.0]], "mouth_dir": [1.0, 0.0, 0.0]}},
	])
	var vdoc := GLTFDocument.new()
	var vst := GLTFState.new()
	var vrc := vdoc.append_from_buffer(valid_glb, "res://", vst)
	var vimp := vdoc.generate_scene(vst) as Node3D if vrc == OK else null
	var vpack_path := "res://fx/test/fixtures/thruster_3140_glb_yaw45_mix.tscn"
	var vpacked := PackedScene.new()
	vpacked.pack(vimp)
	vimp.free()
	vpacked.take_over_path(vpack_path)
	var prev_m_mix = SV._manifest
	SV._manifest = {"ships": {"V17_37": {"res": vpack_path}}}
	var sv_mix := SV.new()
	world.add_child(sv_mix)
	sv_mix.set_process(false)
	sv_mix.setup({"id": "v17_yaw45_mix", "fac": "sunward", "cls": "Battleship", "facing": 0}, Vector3.ZERO)
	SV._manifest = prev_m_mix
	sv_mix.rotation.y = PI * 0.25
	var mix_attach = sv_mix._attach_hull()
	var ovf_local := Vector3(2.52e38, 0.4, 2.52e38)
	var ovf_world_check: Vector3 = sv_mix.to_global(sv_mix._jet_motion() * ovf_local)
	# Replace ONLY the port mount's mouths with the locally-finite 2.52e38 pair that overflows at 45 deg world yaw;
	# keep the starboard mount completely valid to prove valid jets stay untouched while overflowing ones skip.
	var port_pt: Dictionary = {}
	var stbd_pt: Dictionary = {}
	for pt in mix_attach.points.get("rcs", []):
		if (pt["p"] as Vector3).z < 0.0:
			pt["mouths"] = [ovf_local, Vector3(2.52e38, 0.41, 2.52e38)]
			port_pt = pt
		else:
			stbd_pt = pt
	var pre_jets: int = sv_mix.jet_count
	var pre_emit: int = sv_mix.puff_emitted_count
	var port_origins := sv_mix.jet_bore_origins(sv_mix._jet_aim_in_view(Vector3(sv_mix.L * 0.4, 0.2, -sv_mix.half_w)), Vector3(0, 0, -1), Vector3(0, 0, -1))
	sv_mix._puff(sv_mix._jet_aim_in_view(Vector3(sv_mix.L * 0.4, 0.2, -sv_mix.half_w)), Vector3(0, 0, -1), 1.0, Vector3(0, 0, -1))
	var after_port_jets: int = sv_mix.jet_count
	var after_port_emit: int = sv_mix.puff_emitted_count
	var stbd_origins := sv_mix.jet_bore_origins(sv_mix._jet_aim_in_view(Vector3(sv_mix.L * 0.4, 0.2, sv_mix.half_w)), Vector3(0, 0, 1), Vector3(0, 0, 1))
	sv_mix._puff(sv_mix._jet_aim_in_view(Vector3(sv_mix.L * 0.4, 0.2, sv_mix.half_w)), Vector3(0, 0, 1), 1.0, Vector3(0, 0, 1))
	var stbd_worlds: Array = sv_mix.last_puff_rcs.get("bore_worlds", [])
	var stbd_worlds_ok: bool = stbd_worlds.size() == 2 and (stbd_worlds[0] as Vector3).is_finite() and (stbd_worlds[1] as Vector3).is_finite()
	var stbd_wdir_ok: bool = (sv_mix.last_puff_rcs.get("world_dir", Vector3.ZERO) as Vector3).is_finite() and (sv_mix.last_puff_rcs.get("world_dir", Vector3.ZERO) as Vector3).length() > 0.99
	_check(ovf_local.is_finite() and not ovf_world_check.is_finite()
		and mix_attach.rcs_mouths_authored
		and port_origins.is_empty() and after_port_jets == pre_jets and after_port_jets == 0
		and after_port_emit == pre_emit and after_port_emit == 0 and sv_mix.puff_fallback_count == 0
		and stbd_origins.size() == 2 and sv_mix.jet_count == pre_jets + 1 and sv_mix.puff_emitted_count == pre_emit + 1
		and stbd_worlds_ok and stbd_wdir_ok,
		"45 deg yaw world-overflow skips overflowing port movement RCS (jet_count=%d, emit=%d, 0 fallback) while keeping valid starboard jets finite (jet_count=%d, emit=%d)"
		% [after_port_jets, after_port_emit, sv_mix.jet_count, sv_mix.puff_emitted_count])
	# Per-frame _puffs_step guard: overflowing live puff retires cleanly without writing INF; valid live puff stays finite.
	var bad_puff_mi := SV.build_rcs_jet("sunward", Vector3(0, 0, -1), 1.4, 0.2, 0.4, 0.7, 0.1)
	bad_puff_mi.top_level = true
	sv_mix.add_child(bad_puff_mi)
	bad_puff_mi.global_position = Vector3.ZERO
	var ok_puff_mi := SV.build_rcs_jet("sunward", Vector3(0, 0, 1), 1.4, 0.2, 0.4, 0.7, 0.4)
	ok_puff_mi.top_level = true
	sv_mix.add_child(ok_puff_mi)
	ok_puff_mi.global_position = Vector3.ZERO
	sv_mix.puffs.append({"n": bad_puff_mi, "rcs": true, "t": 0.0, "life": 0.5, "style": "gas", "nozzle": ovf_local, "out": Vector3(0, 0, -1)})
	sv_mix.puffs.append({"n": ok_puff_mi, "rcs": true, "t": 0.0, "life": 0.5, "style": "gas", "nozzle": (stbd_pt["mouths"] as Array)[0], "out": Vector3(0, 0, 1)})
	sv_mix._puffs_step(0.016)
	_check(sv_mix.puffs.size() == 1 and not bad_puff_mi.visible and bad_puff_mi.global_position.is_finite()
		and ok_puff_mi.visible and ok_puff_mi.global_position.is_finite(),
		"ShipView._puffs_step retires overflowing 45 deg puff without writing INF and keeps valid puff finite")
	# Recoil path (fx_ship._emit_sunward_recoil_rcs and _step_recoil_jets) on the same 45 deg yawed ship.
	var mix_meshes: Array = []
	for m in sv_mix.meshes:
		mix_meshes.append(m)
	fx.add_ship("v17_yaw45_mix_fx", sv_mix, {"faction": "sunward", "cls": "Battleship", "size": 1.0,
		"meshes": mix_meshes, "cut_on_arrival": false})
	var fs_mix = fx.ships["v17_yaw45_mix_fx"]
	var bad_rec_hit := {"p": port_pt["p"], "n": Vector3(0, 0, -1), "f": port_pt["f"], "src": "hp",
		"mouths": [ovf_local, Vector3(2.52e38, 0.41, 2.52e38)], "mouth_dir": port_pt["mouth_dir"]}
	var ok_rec_hit := {"p": stbd_pt["p"], "n": Vector3(0, 0, 1), "f": stbd_pt["f"], "src": "hp",
		"mouths": stbd_pt["mouths"], "mouth_dir": stbd_pt["mouth_dir"]}
	var bad_rec_ok: bool = fs_mix._emit_sunward_recoil_rcs(fx, bad_rec_hit, Vector3(0, 0, -1), Vector3.ZERO, Vector3(0, 0, -1), 0.85)
	var after_bad_rec_cnt: int = fs_mix.recoil_rcs_count
	var after_bad_rec_jets: int = fs_mix._recoil_jets.size()
	var ok_rec_ok: bool = fs_mix._emit_sunward_recoil_rcs(fx, ok_rec_hit, Vector3(0, 0, 1), Vector3.ZERO, Vector3(0, 0, 1), 0.85)
	var rec_valid_finite: bool = fs_mix._recoil_jets.size() == 2 and (fs_mix._recoil_jets[0]["n"] as Node3D).global_position.is_finite() and (fs_mix._recoil_jets[1]["n"] as Node3D).global_position.is_finite()
	# Also verify _step_recoil_jets retires an overflowing live recoil jet without writing INF while keeping the 2 valid ones.
	var bad_rec_mi := SV.build_rcs_jet("sunward", Vector3(0, 0, -1), 1.4, 0.2, 0.4, 0.7, 0.2)
	bad_rec_mi.top_level = true
	sv_mix.add_child(bad_rec_mi)
	bad_rec_mi.global_position = Vector3.ZERO
	fs_mix._recoil_jets.append({"n": bad_rec_mi, "p": ovf_local, "d": Vector3(0, 0, -1), "t": 0.0, "life": 0.5})
	fs_mix._step_recoil_jets(0.016)
	var rec_after_step_ok: bool = fs_mix._recoil_jets.size() == 2 and not bad_rec_mi.visible and bad_rec_mi.global_position.is_finite()
	for rj in fs_mix._recoil_jets:
		rec_after_step_ok = rec_after_step_ok and (rj["n"] as Node3D).global_position.is_finite()
	_check(fs_mix.hull.rcs_mouths_authored and not bad_rec_ok and after_bad_rec_cnt == 0 and after_bad_rec_jets == 0
		and fs_mix.recoil_rcs_fallback_count == 0 and ok_rec_ok and rec_valid_finite and rec_after_step_ok,
		"45 deg yaw world-overflow skips overflowing recoil RCS and retires overflowing _step_recoil_jets entry while keeping valid recoil jets finite")
	fx.remove_ship("v17_yaw45_mix_fx")
	sv_mix.clear_rcs_puffs()
	sv_mix.free()


func _is_strict_violet(c: Color) -> bool:
	return c.b > c.r and c.r > c.g


func _check_six_faction_rollout(world: Node3D, fx: FX) -> void:
	# 1. All 6 factions' canon throat styles, shapes, and aspect propagation.
	var faction_specs := [
		{"fac": "sunward", "shape": "circle", "style": 0, "w": 0.10, "h": 0.10, "aspect": 1.0, "recess": 0.024, "inner_r": 0.025, "bores": 2, "ag": 1.0},
		{"fac": "meridian", "shape": "rect", "style": 1, "w": 0.11, "h": 0.05, "aspect": 2.2, "recess": 0.032, "inner_r": 0.022, "bores": 2, "ag": 1.0},
		{"fac": "hullbreakers", "shape": "circle", "style": 2, "w": 0.10, "h": 0.10, "aspect": 1.0, "recess": 0.026, "inner_r": 0.028, "bores": 4, "ag": 1.0},
		{"fac": "chorus", "shape": "vent", "style": 3, "w": 0.09, "h": 0.09, "aspect": 1.0, "recess": 0.024, "inner_r": 0.022, "bores": 1, "ag": 0.0},
		{"fac": "glasswrights", "shape": "optic", "style": 4, "w": 0.086, "h": 0.088, "aspect": 0.977273, "recess": 0.016, "inner_r": 0.022, "bores": 1, "ag": 0.0},
		{"fac": "eclipse", "shape": "ring", "style": 5, "w": 0.10, "h": 0.10, "aspect": 1.0, "recess": 0.020, "inner_r": 0.030, "bores": 1, "ag": 0.0},
	]
	var seen_styles := {}
	for fspec in faction_specs:
		var fid: String = str(fspec["fac"])
		var sid := "rollout_" + fid
		var rec := _build_fixture_ship(world, fx, sid, fid, 14.5, [{
			"pos": Vector3(-0.5, 0.0, 0.0),
			"extras": {
				"kind": "engine", "radius": 0.05, "shape": fspec["shape"],
				"width": fspec["w"], "height": fspec["h"], "aspect": fspec["aspect"],
				"recess": fspec["recess"], "inner_r": fspec["inner_r"],
			},
		}])
		var sh = rec["ship"]
		var nz: Dictionary = sh.hull.nozzles[0]
		var lay: Dictionary = sh._nozzle_layout[0]
		var mat_style := int(roundf(float(sh._eng_mat.get_shader_parameter("throat_style"))))
		var mat_aspect := float(sh._eng_mat.get_shader_parameter("throat_aspect"))
		seen_styles[mat_style] = true
		_check(str(nz["shape"]) == str(fspec["shape"])
			and is_equal_approx(float(nz["aspect"]), float(fspec["aspect"]))
			and mat_style == int(fspec["style"])
			and absf(mat_aspect - float(fspec["aspect"])) < 0.01
			and str(lay["shape"]) == str(fspec["shape"])
			and ((lay["throat_p"] as Vector3) - (lay["p"] as Vector3)).dot(lay["d"] as Vector3) < -0.05
			and not bool(lay["has_corona"]),
			"%s nozzle shape=%s aspect=%.2f style=%d recess propagates cleanly into FXShip"
			% [fid, str(nz["shape"]), mat_aspect, mat_style])
		# ShipView recessed nozzle_glows per faction (real hp_eng hides floating dots).
		var sv := SV.new()
		sv.fac = fid
		sv.L = 14.5
		sv.tp = TP.of(fid)
		sv.hull_pivot = Node3D.new()
		sv.add_child(sv.hull_pivot)
		sv.hull = Node3D.new()
		sv.hull.scale = Vector3.ONE * 14.5
		sv.hull_pivot.add_child(sv.hull)
		var hp_e := Node3D.new()
		hp_e.name = "hp_eng_0"
		hp_e.position = Vector3(-0.5, 0.0, 0.0)
		hp_e.rotation_degrees = Vector3(0.0, 90.0, 0.0)
		hp_e.set_meta("extras", {
			"kind": "engine", "radius": 0.05, "shape": fspec["shape"],
			"width": fspec["w"], "height": fspec["h"], "aspect": fspec["aspect"],
			"recess": fspec["recess"], "inner_r": fspec["inner_r"],
		})
		sv.hull.add_child(hp_e)
		world.add_child(sv)
		sv._engines()
		var g0 := sv.nozzle_glows[0] as Sprite3D if sv.nozzle_glows.size() == 1 else null
		var g_recess := ((g0.global_position - hp_e.global_position).dot(-hp_e.global_basis.z.normalized())) if g0 != null else 1.0
		var parked_mod := g0.modulate if g0 != null else Color.BLACK
		sv.set_fallback_drive(1.0)
		var burn_mod := g0.modulate if g0 != null else Color.BLACK
		_check(g0 != null and g0.visible and not sv.engines[0].visible and is_zero_approx(sv.engines[0].modulate.a)
			and g_recess < -0.02 and str(g0.get_meta("throat_shape", "")) == str(fspec["shape"])
			and not parked_mod.is_equal_approx(burn_mod),
			"%s ShipView recessed nozzle_glow sits inside hp_eng (dot=%.3f), hides fallback dots, and ramps parked->burn"
			% [fid, g_recess])
		if fid == "eclipse":
			_check(_is_strict_violet(parked_mod) and _is_strict_violet(burn_mod),
				"Eclipse ShipView recessed nozzle_glow stays strictly violet (R372) parked=%s burn=%s" % [str(parked_mod), str(burn_mod)])
		sv.free()
		fx.remove_ship(sid)
		(rec["body"] as Node).free()
	_check(seen_styles.size() == 6, "All 6 factions have distinct recessed throat_style values (got %d)" % seen_styles.size())

	# 2. Invalid/non-finite nozzle extras guard in fx_hull._kit_nozzles.
	var bad_rec := _build_fixture_ship(world, fx, "bad_shape_guard", "meridian", 14.5, [{
		"pos": Vector3(-0.5, 0.0, 0.0),
		"extras": {"kind": "engine", "radius": 0.05, "shape": "hex_prism", "width": INF, "height": -2.0, "recess": NAN, "inner_r": INF},
	}])
	var bad_nz: Dictionary = bad_rec["ship"].hull.nozzles[0]
	_check(str(bad_nz["shape"]) == "circle" and is_finite(float(bad_nz["width"])) and float(bad_nz["width"]) > 0.0
		and is_finite(float(bad_nz["height"])) and float(bad_nz["height"]) > 0.0
		and is_finite(float(bad_nz["recess"])) and float(bad_nz["recess"]) >= 0.0
		and is_finite(float(bad_nz["inner_r"])) and float(bad_nz["inner_r"]) > 0.0,
		"fx_hull._kit_nozzles rejects unknown shape and non-finite bounds with safe positive defaults")
	fx.remove_ship("bad_shape_guard")
	(bad_rec["body"] as Node).free()

	# 3. Eclipse R372 strict violet-only guard (never orange or green) across throat, plume, RCS, and emitted splinters.
	var ec_tp := TP.throat_palette("eclipse")
	var ec_throat_ok := true
	for ck in ["deep", "mid", "hot", "burn", "base", "parked_col", "burn_col"]:
		if not _is_strict_violet(ec_tp[ck] as Color):
			ec_throat_ok = false
	var ec_burn_ok := true
	for stop: Array in TP.drive_ramp("eclipse")["stops"]:
		ec_burn_ok = ec_burn_ok and _is_strict_violet(stop[0] as Color)
	var ec_rcs := TP.palette("eclipse")
	_check(ec_throat_ok and ec_burn_ok
		and _is_strict_violet(ec_rcs["core"] as Color) and _is_strict_violet(ec_rcs["wash"] as Color),
		"Eclipse R372 violet-only guard holds across throat_palette, drive_ramp, and RCS palette (zero orange/green)")
	# Eclipse emits only the violet authored damage splinters, with no looping drive streaks.
	var ec_rec := _build_fixture_ship(world, fx, "eclipse_ember_r372", "eclipse", 18.0, [{
		"pos": Vector3(-0.5, 0.0, 0.0),
		"extras": {"kind": "engine", "radius": 0.05, "shape": "ring", "width": 0.10, "height": 0.10, "aspect": 1.0, "recess": 0.02, "inner_r": 0.03},
	}])
	var ec_sh = ec_rec["ship"]
	var no_embers: bool = ec_sh._eng_node != null and not ec_sh._eng_node.has_node("fx_drive_sparks")
	fx.pools["stk"].flush()
	ec_sh.sick_nozzle = 0
	ec_sh._cough(fx)
	ec_sh.dead_nozzles = [0]
	ec_sh._stern_sparks(fx)
	# issue 4154: a cough and a dead nozzle throw the obsidian card, never streaks
	var shed := fx.get_children().filter(func(n): return n.has_meta("combat_vfx_asset") and n.get_meta("combat_vfx_asset") == "motes_obsidian" and n.visible)
	var shed_violet: bool = fx.pools["stk"].n_pending == 0
	for card in shed:
		var sc: Vector3 = card.material_override.get_shader_parameter("tint")
		shed_violet = shed_violet and _is_strict_violet(Color(sc.x, sc.y, sc.z))
	_check(no_embers and not shed.is_empty() and shed_violet,
		"Eclipse has zero looping drive embers and its sputter/stern splinters (%d) are strictly violet per R372 (zero gold/orange/green)" % shed.size())
	fx.remove_ship("eclipse_ember_r372")
	(ec_rec["body"] as Node).free()

	# Blocker #3 + Run 2 SPIR-V regression (RULEBOOK 6.9a / SmoothStep edge0 < edge1): every throat_mode style must be
	# 100% authored-atlas gated with zero non-zero procedural floor, zero negative-base pow, and strictly ascending smoothstep edges.
	var tm_idx := SH.SPRITE.find("if (throat_mode > 0.5)")
	var tm_end := SH.SPRITE.find("} else if (k == 5)", tm_idx)
	var tm_src := SH.SPRITE.substr(tm_idx, tm_end - tm_idx) if (tm_idx >= 0 and tm_end > tm_idx) else ""
	var ss_re := RegEx.new()
	ss_re.compile("smoothstep\\(\\s*([-+]?[0-9]*\\.?[0-9]+)\\s*,\\s*([-+]?[0-9]*\\.?[0-9]+)\\s*,")
	var ss_matches := ss_re.search_all(tm_src)
	var ss_ascending := ss_matches.size() >= 5
	for sm in ss_matches:
		if float(sm.get_string(1)) >= float(sm.get_string(2)):
			ss_ascending = false
			break
	_check(not tm_src.is_empty()
		and not tm_src.contains("(0.45 +") and not tm_src.contains("(0.52 +") and not tm_src.contains("(0.35 +")
		and not tm_src.contains("pow((r -")
		and ss_ascending
		and tm_src.contains("float slot_mask = (1.0 - smoothstep(0.04, 0.24, box_d));")
		and tm_src.contains("float lip_band = (1.0 - smoothstep(0.08, 0.24, box_d)) * smoothstep(0.0, 0.14, box_d) * body;")
		and tm_src.contains("float focus_ring = exp(-(fd * fd)) * body;")
		and tm_src.contains("float shade_disc = (1.0 - smoothstep(0.42, 0.56, r)) * body;")
		and tm_src.contains("float ec_ring = exp(-(ed * ed)) * body;")
		and tm_src.contains("float inner_lip = exp(-(id * id)) * liner_heat;"),
		"SH.SPRITE throat_mode styles 0..5 are 100%% atlas-gated with zero procedural floor, zero negative-base pow, and %d strictly ascending smoothstep(low, high) calls" % ss_matches.size())

	# 4. Chorus zero-metal organic profile guard.
	var ch_tp := TP.throat_palette("chorus")
	var ch_prof := TP.of("chorus")
	var ch_raw := JSON.parse_string(FileAccess.get_file_as_string("res://fx/faction_looks.json"))
	var ch_metal := float(ch_raw["chorus"]["hull_finish"]["metallic"]) if (ch_raw is Dictionary and ch_raw.has("chorus")) else 1.0
	var ch_mid: Color = ch_tp["mid"]
	var ch_hot: Color = ch_tp["hot"]
	_check(str(ch_tp["shape"]) == "vent" and int(ch_tp["style"]) == 3
		and str(ch_prof["style"]) == "pulse" and int(ch_prof["sparks"]) == 0
		and is_zero_approx(ch_metal)
		and ch_mid.g > ch_mid.b and ch_mid.r > ch_mid.b and ch_hot.g > ch_hot.b,
		"Chorus keeps organic bio-vent profile (metal=0.0, shape=vent, pulse, 0 sparks, bioluminescent amber-lime throat)")

	# 5. Meridian (cool blue-white/cyan rect), Hullbreakers (hot-orange + soot), Glasswrights (warm gold / cyan optic) palettes.
	var mer_tp := TP.throat_palette("meridian")
	var mer_mid: Color = mer_tp["mid"]
	var mer_hot: Color = mer_tp["hot"]
	var cor_tp := TP.throat_palette("hullbreakers")
	var cor_mid: Color = cor_tp["mid"]
	var cor_hot: Color = cor_tp["hot"]
	var gw_tp := TP.throat_palette("glasswrights")
	var gw_mid: Color = gw_tp["mid"]
	var gw_hot: Color = gw_tp["hot"]
	_check(str(mer_tp["shape"]) == "rect" and mer_mid.b > mer_mid.r and mer_hot.b >= mer_hot.g and mer_hot.g > mer_hot.r
		and str(cor_tp["shape"]) == "circle" and cor_mid.r > cor_mid.g and cor_mid.g > cor_mid.b and cor_hot.r > cor_hot.g
		and str(gw_tp["shape"]) == "optic" and gw_mid.b > gw_mid.r and gw_hot.r > gw_hot.b,
		"Meridian (rect blue-white/cyan), Hullbreakers (orange-amber soot), and Glasswrights (gold-white/cyan optic) throat palettes match canon")

	# 6. Modeled RCS mouths across non-Sunward factions (Meridian 2-port, Hullbreakers 4-port, Glasswrights 1-vent, Chorus 1-siphon, Eclipse 3-slot -> 3 ripples + non-finite rejection).
	var m_hit := {"p": Vector3(2.0, 0.0, 1.5), "mouths": [Vector3(2.0, 0.0, 1.6), Vector3(2.2, 0.0, 1.6)], "mouth_dir": Vector3(0.0, 0.0, 1.0)}
	var c_hit := {"p": Vector3(2.0, 0.0, 1.5), "mouths": [Vector3(1.9, 0.1, 1.6), Vector3(2.1, 0.1, 1.6), Vector3(1.9, -0.1, 1.6), Vector3(2.1, -0.1, 1.6)], "mouth_dir": Vector3(0.0, 0.0, 1.0)}
	var i_hit := {"p": Vector3(2.0, 0.0, 1.5), "mouths": [Vector3(2.0, 0.0, 1.5)], "mouth_dir": Vector3(0.0, 0.0, 1.0)}
	var ch_hit := {"p": Vector3(2.0, 0.0, 1.5), "mouths": [Vector3(2.0, 0.0, 1.62)], "mouth_dir": Vector3(0.0, 0.0, 1.0)}
	var e_hit := {"p": Vector3(2.0, 0.0, 1.5), "mouths": [Vector3(1.8, 0.0, 1.65), Vector3(2.0, 0.0, 1.65), Vector3(2.2, 0.0, 1.65)], "mouth_dir": Vector3(0.0, 0.0, 1.0)}
	var e_bad := {"p": Vector3(2.0, 0.0, 1.5), "mouths": [Vector3(1.8, 0.0, 1.65), Vector3(INF, 0.0, 1.65), Vector3(2.2, 0.0, 1.65)], "mouth_dir": Vector3(0.0, 0.0, 1.0)}
	var m_orig := SV.rcs_bore_origins("meridian", m_hit, Vector3(0, 0, 1), 14.5, false)
	var c_orig := SV.rcs_bore_origins("hullbreakers", c_hit, Vector3(0, 0, 1), 14.5, false)
	var i_orig := SV.rcs_bore_origins("glasswrights", i_hit, Vector3(0, 0, 1), 14.5, false)
	var ch_orig := SV.rcs_bore_origins("chorus", ch_hit, Vector3(0, 0, 1), 14.5, false)
	var e_orig := SV.rcs_bore_origins("eclipse", e_hit, Vector3(0, 0, 1), 14.5, false)
	var e_bad_orig := SV.rcs_bore_origins("eclipse", e_bad, Vector3(0, 0, 1), 14.5, false)
	var legacy_mer := SV.rcs_bore_origins("meridian", {"p": Vector3(2.0, 0.0, 1.5)}, Vector3(0, 0, 1), 14.5, true)
	_check(m_orig.size() == 2 and c_orig.size() == 4 and i_orig.size() == 1 and ch_orig.size() == 1
		and e_orig.size() == 3 and e_orig == e_hit["mouths"]
		and e_bad_orig.is_empty() and legacy_mer.size() == 1 and legacy_mer[0].is_equal_approx(Vector3(2.0, 0.0, 1.5)),
		"6-faction rcs_bore_origins resolves exact port counts (M=2, C=4, I=1, Ch=1, Ec=3), rejects non-finite mouths, and keeps legacy fallback")

	# 7. Real baked Hullbreaker A16 fixture (C19_51_unbaked.glb.gz) imports with real hp_eng + 4-bell hp_rcs mouths and splayed per-bore mouth_dirs (~26.6 deg).
	var gz_bytes := FileAccess.get_file_as_bytes("res://fx/test/fixtures/C19_51_unbaked.glb.gz")
	var a16_raw := gz_bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var a16_doc := GLTFDocument.new()
	var a16_st := GLTFState.new()
	var a16_err := a16_doc.append_from_buffer(a16_raw, "", a16_st)
	var a16_root := a16_doc.generate_scene(a16_st) as Node3D if a16_err == OK else null
	if a16_root != null:
		a16_root.scale = Vector3.ONE * 26.0
		world.add_child(a16_root)
		var a16_hull := HULL.new()
		var a16_meshes: Array = []
		for nd in a16_root.find_children("*", "MeshInstance3D", true, false):
			a16_meshes.append(nd)
		a16_hull.analyse(a16_root, a16_meshes, 16)
		var eng_ok := a16_hull.nozzles_from_kit and a16_hull.nozzles.size() == 6
		for nz in a16_hull.nozzles:
			eng_ok = eng_ok and str(nz.get("shape", "")) == "circle" and float(nz.get("recess", 0.0)) > 0.0 and float(nz.get("inner_r", 0.0)) > 0.0
		var rcs_pts: Array = a16_hull.points.get("rcs", [])
		var rcs_ok := a16_hull.rcs_mouths_authored and rcs_pts.size() == 4
		var splay_cos := 1.0 / sqrt(1.25)   # cos(atan(0.5)) ~= 0.894427 (~26.565 deg off pod normal)
		var splay_meta_ok := rcs_pts.size() == 4
		for rp in rcs_pts:
			var ms: Variant = rp.get("mouths")
			var md: Variant = rp.get("mouth_dir")
			var mds: Variant = rp.get("mouth_dirs")
			rcs_ok = rcs_ok and (ms is Array) and (ms as Array).size() == 4 and (md is Vector3) and (md as Vector3).is_finite() and (md as Vector3).length() > 0.99
			if not (mds is Array) or (mds as Array).size() != 4 or not (md is Vector3):
				splay_meta_ok = false
			else:
				var pod_n := (md as Vector3).normalized()
				var dirs_arr: Array = mds as Array
				for bi in 4:
					if not (dirs_arr[bi] is Vector3):
						splay_meta_ok = false
						break
					var bd := (dirs_arr[bi] as Vector3).normalized()
					if absf(bd.dot(pod_n) - splay_cos) > 0.015 or bd.dot(pod_n) > 0.93:
						splay_meta_ok = false
					# Every splayed bore differs cleanly from every other bore in the quad.
					for bj in range(bi + 1, 4):
						if bd.dot((dirs_arr[bj] as Vector3).normalized()) > 0.95:
							splay_meta_ok = false
		_check(eng_ok and rcs_ok and splay_meta_ok,
			"Real A16 GLB fixture imports 6 circle hp_eng bells and 4 four-bell hp_rcs mounts with ~26.6 deg splayed per-bore mouth_dirs")

		# Blocker #1 movement + recoil + follow-rotation regression on the real imported A16 Hullbreaker hull.
		var pod0: Dictionary = rcs_pts[0] if not rcs_pts.is_empty() else {}
		var pod0_dir: Vector3 = (pod0.get("mouth_dir", Vector3(0, 0, -1)) as Vector3).normalized()
		var pod0_dirs: Array = pod0.get("mouth_dirs", [])
		var pod0_p: Vector3 = pod0.get("p", Vector3.ZERO) as Vector3
		var sv_a16 := SV.new()
		sv_a16.fac = "hullbreakers"
		sv_a16.L = 26.0
		sv_a16.tp = TP.of("hullbreakers")
		sv_a16.hull_pivot = Node3D.new()
		sv_a16.add_child(sv_a16.hull_pivot)
		sv_a16.hull = Node3D.new()
		sv_a16.hull_pivot.add_child(sv_a16.hull)
		sv_a16.attach = a16_hull
		sv_a16.rotation.y = deg_to_rad(30.0)
		world.add_child(sv_a16)
		sv_a16._puff(pod0_p, pod0_dir, 0.9, pod0_dir)
		var mov_dirs: Array = sv_a16.last_puff_rcs.get("bore_dirs", [])
		var mov_wdirs: Array = sv_a16.last_puff_rcs.get("bore_world_dirs", [])
		var mov_basis := sv_a16.global_transform.basis.orthonormalized()
		var mov_ok := mov_dirs.size() == 4 and mov_wdirs.size() == 4 and pod0_dirs.size() == 4
		if mov_ok:
			for bi in 4:
				var want_local := (pod0_dirs[bi] as Vector3).normalized()
				var want_world := (mov_basis * want_local).normalized()
				var got_local := (mov_dirs[bi] as Vector3).normalized()
				var got_world := (mov_wdirs[bi] as Vector3).normalized()
				if got_local.dot(want_local) <= 0.999 or got_world.dot(want_world) <= 0.999 or got_local.dot(pod0_dir) > 0.92:
					mov_ok = false
					break
		# Also verify ShipView._puffs_step follow rotation preserves each splayed bore's distinct world axis.
		var puff_follow_ok := mov_ok
		if puff_follow_ok:
			for bi in 4:
				var mi := SV.build_rcs_jet("hullbreakers", mov_wdirs[bi] as Vector3, 2.0, 0.3, 0.6, 0.7, 0.1 * float(bi))
				mi.top_level = true
				sv_a16.add_child(mi)
				sv_a16.puffs.append({"n": mi, "rcs": true, "t": 0.0, "life": 0.5, "style": "gas",
					"nozzle": (pod0["mouths"] as Array)[bi], "out": mov_dirs[bi]})
			sv_a16.rotation.y = deg_to_rad(65.0)
			sv_a16._puffs_step(0.05)
			var rot_basis := sv_a16.global_transform.basis.orthonormalized()
			for bi in 4:
				var mi := sv_a16.puffs[bi]["n"] as MeshInstance3D
				var got_jd := (mi.get_instance_shader_parameter("jet_dir") as Vector3).normalized()
				var want_jd := (rot_basis * (pod0_dirs[bi] as Vector3)).normalized()
				if got_jd.dot(want_jd) <= 0.999 or got_jd.dot((rot_basis * pod0_dir).normalized()) > 0.92:
					puff_follow_ok = false
					break
		sv_a16.clear_rcs_puffs()
		sv_a16.free()
		_check(mov_ok and puff_follow_ok,
			"Hullbreaker A16 movement RCS (_puff + _puffs_step follow) emits all 4 bores along exact ~26.6 deg splayed axes (dot > 0.999)")

		# Recoil path + _step_recoil_jets follow rotation on the real imported A16 hull.
		a16_root.rotation.y = deg_to_rad(25.0)
		fx.add_ship("a16_splay_recoil", a16_root, {"faction": "hullbreakers", "cls": "Battle-barge", "meshes": a16_meshes, "shielded": false})
		var a16_sh = fx.ship("a16_splay_recoil")
		var hit0: Dictionary = a16_sh.hull.jet(pod0_p, a16_sh.hull.c, pod0_dir, pod0_dir)
		var rec_emitted: bool = a16_sh._emit_recoil_rcs(fx, "hullbreakers", hit0, pod0_dir, a16_sh.to_world(hit0["p"]), a16_sh.dir_world(pod0_dir), 0.85)
		var rec_dirs: Array = a16_sh.last_recoil_rcs.get("bore_dirs", [])
		var rec_wdirs: Array = a16_sh.last_recoil_rcs.get("bore_world_dirs", [])
		var rec_basis: Basis = a16_sh.xf().basis
		var rec_ok: bool = rec_emitted and rec_dirs.size() == 4 and rec_wdirs.size() == 4 and (a16_sh._recoil_jets as Array).size() == 4
		if rec_ok:
			for bi in 4:
				var want_local := (pod0_dirs[bi] as Vector3).normalized()
				var want_world: Vector3 = (rec_basis * want_local).normalized()
				var got_local := (rec_dirs[bi] as Vector3).normalized()
				var got_world := (rec_wdirs[bi] as Vector3).normalized()
				var mi := a16_sh._recoil_jets[bi]["n"] as MeshInstance3D
				var got_jd := (mi.get_instance_shader_parameter("jet_dir") as Vector3).normalized()
				if got_local.dot(want_local) <= 0.999 or got_world.dot(want_world) <= 0.999 or got_jd.dot(want_world) <= 0.999 or got_local.dot(pod0_dir) > 0.92:
					rec_ok = false
					break
		var rec_follow_ok: bool = rec_ok
		if rec_follow_ok:
			a16_root.rotation.y = deg_to_rad(60.0)
			a16_sh._step_recoil_jets(0.05)
			var rot_xf: Transform3D = a16_sh.xf()
			for bi in 4:
				var mi := a16_sh._recoil_jets[bi]["n"] as MeshInstance3D
				var got_jd := (mi.get_instance_shader_parameter("jet_dir") as Vector3).normalized()
				var want_jd: Vector3 = (rot_xf.basis * (pod0_dirs[bi] as Vector3)).normalized()
				if got_jd.dot(want_jd) <= 0.999 or got_jd.dot((rot_xf.basis * pod0_dir).normalized()) > 0.92:
					rec_follow_ok = false
					break
		# Also verify malformed/zero per-bore mouth_dirs entry falls back cleanly to pod normal without NaN/INF.
		var fallback_samples := SV.rcs_bore_samples("hullbreakers", {
			"p": Vector3(2.0, 0.0, 1.5),
			"mouths": [Vector3(1.9, 0.1, 1.6), Vector3(2.1, -0.1, 1.6)],
			"mouth_dir": Vector3(0.0, 0.0, 1.0),
			"mouth_dirs": [Vector3(INF, 0.0, 1.0), Vector3(0.0, 0.0, 0.0)],
		}, Vector3(0.0, 0.0, 1.0), 26.0, false)
		var fallback_ok := fallback_samples.size() == 2 \
			and (fallback_samples[0]["d"] as Vector3).is_equal_approx(Vector3(0.0, 0.0, 1.0)) \
			and (fallback_samples[1]["d"] as Vector3).is_equal_approx(Vector3(0.0, 0.0, 1.0))
		_check(rec_ok and rec_follow_ok and fallback_ok,
			"Hullbreaker A16 recoil RCS (_emit_recoil_rcs + _step_recoil_jets follow) fires along exact ~26.6 deg splayed axes and guards bad per-bore dirs")
		fx.remove_ship("a16_splay_recoil")
		a16_root.free()
	else:
		_check(false, "Real A16 GLB fixture failed to import via GLTFDocument (err=%d)" % a16_err)


func _check_bore_raycast_recess_guard(world: Node3D) -> void:
	const SCALE := 20.0
	for hcode in ["H10_23", "C14s_23"]:
		# Case A: modern/Stage-2 open-bell nozzle with authored extras.recess stays at exit plane (-0.50 * SCALE),
		# not shoved into the throat back wall at -0.47 * SCALE.
		var body_mod := Node3D.new()
		world.add_child(body_mod)
		var root_mod := Node3D.new()
		root_mod.scale = Vector3.ONE * SCALE
		body_mod.add_child(root_mod)
		var mi_mod := MeshInstance3D.new()
		mi_mod.mesh = _box_mesh(Vector3(0.97, 0.24, 0.34))
		mi_mod.position = Vector3(0.015, 0.0, 0.0)
		root_mod.add_child(mi_mod)
		var core_mod := Node3D.new()
		core_mod.name = "hp_core"
		root_mod.add_child(core_mod)
		var hp_mod := Node3D.new()
		hp_mod.name = "hp_eng_0"
		hp_mod.position = Vector3(-0.50, 0.0, 0.0)
		hp_mod.rotation_degrees = Vector3(0.0, 90.0, 0.0)
		hp_mod.set_meta("extras", {"kind": "engine", "radius": 0.045, "shape": "circle", "recess": 0.02, "inner_r": 0.022})
		root_mod.add_child(hp_mod)
		var h_mod := HULL.new()
		h_mod.code = hcode
		h_mod.analyse(body_mod, [mi_mod], 0)
		var nz_mod: Dictionary = h_mod.nozzles[0] if not h_mod.nozzles.is_empty() else {}
		_check(not nz_mod.is_empty() and bool(nz_mod.get("recess_authored", false))
			and is_equal_approx((nz_mod["p"] as Vector3).x, -0.50 * SCALE),
			"%s modern open-bell nozzle with authored recess keeps exit plane x=%.2f (got %.2f)"
			% [hcode, -0.50 * SCALE, (nz_mod.get("p", Vector3.ZERO) as Vector3).x])
		body_mod.free()

		# Case B: legacy pre-3140 nozzle without extras.recess behind stern (-0.52) still seats onto stern wall (-0.50).
		var body_leg := Node3D.new()
		world.add_child(body_leg)
		var root_leg := Node3D.new()
		root_leg.scale = Vector3.ONE * SCALE
		body_leg.add_child(root_leg)
		var mi_leg := MeshInstance3D.new()
		mi_leg.mesh = _box_mesh(Vector3(1.0, 0.24, 0.34))
		root_leg.add_child(mi_leg)
		var core_leg := Node3D.new()
		core_leg.name = "hp_core"
		root_leg.add_child(core_leg)
		var hp_leg := Node3D.new()
		hp_leg.name = "hp_eng_0"
		hp_leg.position = Vector3(-0.52, 0.0, 0.0)
		hp_leg.rotation_degrees = Vector3(0.0, 90.0, 0.0)
		hp_leg.set_meta("extras", {"kind": "engine", "radius": 0.045})
		root_leg.add_child(hp_leg)
		var h_leg := HULL.new()
		h_leg.code = hcode
		h_leg.analyse(body_leg, [mi_leg], 0)
		var nz_leg: Dictionary = h_leg.nozzles[0] if not h_leg.nozzles.is_empty() else {}
		_check(not nz_leg.is_empty() and not bool(nz_leg.get("recess_authored", true))
			and is_equal_approx((nz_leg["p"] as Vector3).x, -0.50 * SCALE),
			"%s legacy nozzle without recess seats onto stern wall x=%.2f (got %.2f)"
			% [hcode, -0.50 * SCALE, (nz_leg.get("p", Vector3.ZERO) as Vector3).x])
		body_leg.free()


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0})

	_check_nozzle_metadata_contract(world, fx)
	_check_bore_raycast_recess_guard(world)
	_check_sunward_parked_and_cruise(world, fx)
	_check_podium_and_non_sunward(world, fx)
	_check_six_faction_rollout(world, fx)
	_check_exported_rcs_mouths_and_bob_lock(world, fx)
	_check_actual_glb_rcs_regressions(world, fx)
	_check_look_bench_rows()
	_check_drive_burn_3904(world, fx)

	fx.queue_free()
	await process_frame
	world.queue_free()
	await process_frame
	SV.clear_static()
	FX.clear_static()
	print("THRUSTER_NOZZLE_3140_CHECK %s: %d checks, %d failures" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(1 if failures > 0 else 0)
