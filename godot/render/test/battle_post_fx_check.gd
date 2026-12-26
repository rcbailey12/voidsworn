extends SceneTree

const Look := preload("res://render/look.gd")
const Rig := preload("res://render/camera_rig.gd")
const WorldSky := preload("res://world/world_sky.gd")
const Lens := preload("res://fx/battle_lens.gd")
const TerrainScorch := preload("res://fx/terrain_scorch.gd")
const Battle := preload("res://scenes/battle/battle.tscn")
const POST_FX_FLAGS := ["LUT", "DOF", "SSR", "LENSING", "SHOCKWAVE", "DECALS"]
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, detail: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + detail)


func _save_post_fx_env() -> Dictionary:
	var saved := {}
	for flag in POST_FX_FLAGS:
		var variable := "VS_BATTLE_" + str(flag)
		saved[variable] = OS.get_environment(variable) if OS.has_environment(variable) else null
	return saved


func _restore_post_fx_env(saved: Dictionary) -> void:
	for variable in saved:
		if saved[variable] == null:
			OS.unset_environment(variable)
		else:
			OS.set_environment(variable, str(saved[variable]))


func _check_post_fx_flags() -> void:
	var windowed := func() -> String: return "Windows"
	var headless := func() -> String: return "headless"
	var forward_plus := func() -> String: return "forward_plus"
	var mobile := func() -> String: return "mobile"
	var compatibility := func() -> String: return "gl_compatibility"

	var saved := _save_post_fx_env()
	OS.unset_environment("VS_BATTLE_LUT")
	_check(Look.post_fx_enabled("LUT", windowed, forward_plus), "LUT defaults on in Forward+")
	_check(not Look.post_fx_enabled("LUT", headless, forward_plus), "LUT defaults off in headless")
	_check(not Look.post_fx_enabled("LUT", windowed, mobile), "LUT defaults off in Mobile")
	OS.set_environment("VS_BATTLE_LUT", "0")
	_check(not Look.post_fx_enabled("LUT", windowed, forward_plus), "VS_BATTLE_LUT=0 turns off the grade")
	OS.set_environment("VS_BATTLE_LUT", "other")
	_check(Look.post_fx_enabled("LUT", windowed, forward_plus), "only 0 turns off the Forward+ grade")
	_restore_post_fx_env(saved)

	# issue 3062 (R554 item 8): a flag in Look.POST_FX_ON is on by default in Forward+ with its own off switch; the rest
	# (the approved effects until their PC look passes, and LENSING and DECALS until Ryan picks) stay opt in
	saved = _save_post_fx_env()
	var on_flags: Array = Look.POST_FX_ON.filter(func(f): return f != "LUT")
	for flag in ["DOF", "SSR", "LENSING", "SHOCKWAVE", "DECALS"]:
		var variable := "VS_BATTLE_" + str(flag)
		OS.unset_environment(variable)
		if flag in on_flags:
			_check(Look.post_fx_enabled(flag, windowed, forward_plus), flag + " defaults on in Forward+")
			OS.set_environment(variable, "0")
			_check(not Look.post_fx_enabled(flag, windowed, forward_plus), flag + " turns off at 0")
			for other in on_flags:
				if other != flag:
					_check(Look.post_fx_enabled(other, windowed, forward_plus), other + " stays on when only " + flag + " is off")
			OS.unset_environment(variable)
		else:
			_check(not Look.post_fx_enabled(flag, windowed, forward_plus), flag + " defaults off in Forward+")
			OS.set_environment(variable, "0")
			_check(not Look.post_fx_enabled(flag, windowed, forward_plus), flag + " stays off at 0")
			OS.set_environment(variable, "other")
			_check(not Look.post_fx_enabled(flag, windowed, forward_plus), flag + " stays off at other values")
			OS.set_environment(variable, "1")
			_check(Look.post_fx_enabled(flag, windowed, forward_plus), flag + " turns on at 1")
			OS.unset_environment(variable)
	_check(Look.POST_FX_APPROVED == ["LUT", "DOF", "SSR", "SHOCKWAVE"], "Ryan's approved post effects are listed (R554)")
	_restore_post_fx_env(saved)

	saved = _save_post_fx_env()
	for flag in POST_FX_FLAGS:
		OS.set_environment("VS_BATTLE_" + flag, "1")
		_check(Look.post_fx_enabled(flag, windowed, forward_plus), flag + " turns on at 1 in Forward+")
		_check(not Look.post_fx_enabled(flag, windowed, mobile), flag + " stays off in Mobile")
		_check(not Look.post_fx_enabled(flag, windowed, compatibility), flag + " stays off in Compatibility")
		_check(not Look.post_fx_enabled(flag, headless, forward_plus), flag + " stays off in headless")
	_restore_post_fx_env(saved)

	saved = _save_post_fx_env()
	for flag in POST_FX_FLAGS:
		for value in ["", "1", "other"]:
			OS.set_environment("VS_BATTLE_" + flag, value)
			_check(not Look.post_fx_enabled(flag, headless, forward_plus),
				flag + " stays off in headless whatever VS_BATTLE_" + flag + " says")
	_restore_post_fx_env(saved)

	saved = _save_post_fx_env()
	OS.unset_environment("VS_BATTLE_LUT")
	_check(Look.post_fx_enabled("LUT", windowed, forward_plus),
		"the grade decision allows the default grade when the renderer allows it")
	OS.set_environment("VS_BATTLE_LUT", "1")
	_check(Look.post_fx_enabled("LUT", windowed, forward_plus),
		"VS_BATTLE_LUT=1 builds the grade when the renderer allows it")
	var grade := Look.battle_lut("frontier")
	_check(grade != null and grade.get_width() == 33 and grade.get_height() == 33 and grade.get_depth() == 33,
		"the Forward+ grade texture is ready to build")
	_restore_post_fx_env(saved)


func _run() -> void:
	_check_post_fx_flags()
	var textures := {}
	for region in WorldSky.REGION:
		var lut := Look.battle_lut(region)
		_check(lut != null and lut.get_width() == 33 and lut.get_height() == 33 and lut.get_depth() == 33,
			region + " must import as a 33 x 33 x 33 Texture3D")
		if lut != null:
			textures[lut.resource_path] = true
	_check(textures.size() == WorldSky.REGION.size(), "each region needs its own grade")
	_check(Look.battle_lut("unknown") == Look.battle_lut("frontier"), "unknown regions fall back to Frontier")
	for faction in ["glasswrights", "eclipse"]:
		_check(Look.ssr_candidate("max", [{"fac": faction}]), faction + " qualifies for Max SSR")
		_check(not Look.ssr_candidate("high", [{"fac": faction}]), "High does not qualify")
		_check(Look.ssr_candidate("max", [{"fac": faction, "dead": true}]),
			"dead " + faction + " hull keeps Max SSR steady (no mid-battle look flip)")
		_check(Look.ssr_candidate("max", [{"fac": faction, "fled": true}]),
			"fled " + faction + " hull keeps Max SSR steady (no mid-battle look flip)")
		_check(not Look.ssr_candidate("max", [{"fac": faction, "squadron": true}]),
			"squadron hulls alone do not qualify")
	_check(not Look.ssr_candidate("max", [{"fac": "sunward"}]), "opaque metal fleet leaves SSR off")
	_check(not Look.ssr_candidate("max", [{"fac": "chorus"}]), "satin Chorus shell leaves SSR off (issue 3018)")

	var lens := Lens.new()
	_check(not lens.enabled, "a fresh compositor is idle")
	lens.set_lenses(Vector4.ZERO, 0.0, Vector4(0.5, 0.5, 0.1, 0.25))
	_check(lens.enabled, "an active shockwave wakes the compositor")
	lens.set_lenses(Vector4.ZERO, 0.0, Vector4.ZERO)
	_check(not lens.enabled, "removing the sources turns the compositor off")
	var pose := Transform3D(Basis.from_scale(Vector3(2, 3, 4)), Vector3(9, 5, -7))
	var surface := TerrainScorch.surface_hit(BoxMesh.new(), pose)
	_check(not surface.is_empty() and is_equal_approx(surface["position"].y, 6.5) and surface["normal"].is_equal_approx(Vector3.UP),
		"a mark attaches on the real transformed surface")
	# Neon r2 note 3: a station mark lands on a face a camera above can see, never under a covering part
	var st := Node3D.new()
	root.add_child(st)
	var base := MeshInstance3D.new()
	base.mesh = BoxMesh.new()
	base.scale = Vector3(20, 2, 20)
	st.add_child(base)
	var deck := MeshInstance3D.new()
	deck.mesh = BoxMesh.new()
	deck.scale = Vector3(8, 1, 8)
	deck.position = Vector3(0, 1.5, 0)
	st.add_child(deck)
	var hidden := MeshInstance3D.new()
	hidden.mesh = BoxMesh.new()
	hidden.scale = Vector3(4, 0.2, 4)
	hidden.position = Vector3(0, -0.5, 0)
	st.add_child(hidden)
	TerrainScorch.station(st)
	var marks := st.find_children("*", "Decal", true, false)
	var marks_ok := marks.size() >= 2 and hidden.find_children("*", "Decal", true, false).is_empty()
	for m in marks:
		var d := m as Decal
		marks_ok = marks_ok and d.global_basis.y.normalized().y > 0.3 and d.global_position.y >= 0.99
	_check(marks_ok, "station marks sit on top faces a camera above can see, none on a covered part (%d marks)" % marks.size())
	st.queue_free()

	var b = Battle.instantiate()
	b.external = true
	root.add_child(b)
	_check(not b.env.adjustment_enabled and not b.env.ssr_enabled and b._battle_lens == null,
		"the headless battle starts without a grade, SSR or compositor")
	var rig := b.cam as Camera3D
	_check(rig.attributes == null, "tactical camera has no DoF resource on entry")
	# Issue 4717 (R601): the zoom's own blur is the only one in battle. A kill cut takes it off and gives it back.
	rig.r = 170.0
	rig.snap()
	rig.set_close_dof(true, 20.0)
	rig._step_close_dof(0.1)
	rig.set_close_dof(false)
	_check(rig.attributes == null, "a kill cut without the zoom blur makes no DoF resource")
	rig.cinema_zoom_dof = true
	rig.r = 30.0
	rig.snap()
	rig._step_close_dof(0.1)
	var attributes := rig.attributes as CameraAttributesPractical
	var full := attributes.dof_blur_amount
	_check(attributes.dof_blur_far_enabled and not attributes.dof_blur_near_enabled and is_equal_approx(full, 0.045)
		and attributes.dof_blur_far_distance > 30.0, "zoomed in, a far-only kernel starts past the subject")
	rig.set_close_dof(true, 20.0)
	var sharp := not attributes.dof_blur_far_enabled and attributes.dof_blur_amount == 0.0
	for i in 20:
		rig._step_close_dof(0.1)
		sharp = sharp and not attributes.dof_blur_far_enabled and attributes.dof_blur_amount == 0.0
	_check(sharp, "the kill cut is sharp at once and stays sharp")
	b.cine_saved = {"a": rig.a, "b": rig.b, "r": 170.0, "t": rig.t}
	b._death_dof = true
	b._kill_let_go()
	_check(rig.r == 170.0 and not attributes.dof_blur_far_enabled, "the camera leaves the kill still sharp")
	rig._step_close_dof(0.2)
	_check(attributes.dof_blur_far_enabled and attributes.dof_blur_amount > 0.0 and attributes.dof_blur_amount < full,
		"release eases the zoom blur back in while the camera flies back (issue 4283)")
	rig._step_close_dof(0.21)
	_check(is_equal_approx(attributes.dof_blur_amount, full) and rig.attributes == attributes, "and it is whole within 0.41 s, on the same lens")
	b.queue_free()
	await process_frame
	print("Battle post-FX headless check: %d failure(s)" % failures)
	quit(1 if failures else 0)
