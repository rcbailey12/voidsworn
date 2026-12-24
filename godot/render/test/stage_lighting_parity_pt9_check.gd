extends SceneTree
## Issue 4440 (Playtest 9 note 016). Run with --headless --path godot --script res://render/test/stage_lighting_parity_pt9_check.gd
## Battle, the shipyard pictures, the flagship podium, the fleet portraits and the campaign map draw a ship with one AgX curve
## and one key 14 degrees above the deck (R596); the map still solves its route inks for that curve; and a legacy hull, baked
## or not, blends its grain over a narrow band while a micro-material hull keeps the soft one.
const GUARD := preload("res://tools/ci/check_guard.gd")
const LOOK := preload("res://render/look.gd")
const SHIP := preload("res://render/ship_view.gd")
const MAP := preload("res://ui/campaign/map3d.gd")
const YARD := preload("res://ui/campaign/shipyard_portrait.gd")
const FLEET := preload("res://ui/campaign/fleet_portrait.gd")
const PODIUM := preload("res://ui/campaign/flagship_podium.gd")
const HULL_FIXTURE := "res://render/test/fixtures/stage_parity_hull.tscn"
const SHIP_ROW := {"uid": "lead", "tpl": "lead"}

class Campaign extends RefCounted:
	var HULLS := {"lead": {"cls": "Cruiser", "cp": 4}}
	func factionOfTpl(_tpl) -> String: return "meridian"

var failures := 0


func _init() -> void:
	GUARD.arm(self, "stage_lighting_parity_pt9_check")
	OS.unset_environment("VS_KEY_ELEV")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


func _run() -> void:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(1.0, 0.25, 0.35)
	var model := MeshInstance3D.new()
	model.mesh = mesh
	var fixture := PackedScene.new()
	fixture.pack(model)
	model.free()
	fixture.take_over_path(HULL_FIXTURE)
	SHIP._manifest = {"ships": {"lead": {"res": HULL_FIXTURE}}}
	_stages()
	_map()
	_grain()
	print("STAGE LIGHTING PARITY PASS" if failures == 0 else "STAGE LIGHTING PARITY FAIL: %d" % failures)
	quit(0 if failures == 0 else 1)


# How far above the deck a light's source stands. A light shines along -Z. Local axes: a stage may still be off the tree.
func _up(light: DirectionalLight3D) -> float:
	return rad_to_deg(asin(light.transform.basis.z.normalized().y))


# The curve and the key of one screen's own scene, against battle's. The key is the strongest sun unless it has a name.
func _screen(label: String, top: Node, key_name := "*") -> void:
	var envs := top.find_children("*", "WorldEnvironment", true, false)
	var suns := top.find_children(key_name, "DirectionalLight3D", true, false)
	_check(envs.size() == 1 and not suns.is_empty(), label + ": one environment and a key light")
	if envs.size() != 1 or suns.is_empty():
		return
	var e: Environment = envs[0].environment
	_check(e.tonemap_mode == Environment.TONE_MAPPER_AGX and is_equal_approx(e.tonemap_exposure, 1.0)
		and is_equal_approx(e.tonemap_agx_white, 12.0) and is_equal_approx(e.tonemap_agx_contrast, 1.25), label + ": battle's AgX curve")
	suns.sort_custom(func(a: Node, b: Node) -> bool: return a.light_energy > b.light_energy)
	var key: DirectionalLight3D = suns[0]
	_check(absf(_up(key) - 14.0) < 0.01, "%s: the key stands 14 degrees above the deck (%.3f)" % [label, _up(key)])
	_check(is_equal_approx(key.light_energy, LOOK.key_energy()) and key.light_color.is_equal_approx(LOOK.KEY_COL), label + ": battle's key strength and colour")


func _stages() -> void:
	# Battle starts from ACES, as battle.gd does, and calls LOOK.apply.
	var battle := Node3D.new()
	root.add_child(battle)
	var we := WorldEnvironment.new()
	we.environment = Environment.new()
	we.environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	battle.add_child(we)
	var key := DirectionalLight3D.new()
	var fill := DirectionalLight3D.new()
	battle.add_child(key)
	battle.add_child(fill)
	LOOK.apply(we.environment, key, fill, {"quality": "max"})
	_screen("Battle", battle)
	# The comparison switch still tips every stage with battle (issue 4404).
	OS.set_environment("VS_KEY_ELEV", "30")
	LOOK.apply_ship_stage_env(we.environment, key, null, 90.0)
	_check(absf(_up(key) - 30.0) < 0.01, "VS_KEY_ELEV tips the stage key too")
	OS.unset_environment("VS_KEY_ELEV")
	battle.free()

	# The two shipyard pictures build no viewport headless, so their shared stage is called as they call it.
	for yaw in [34.0, 25.0]:
		var yard := Node3D.new()
		root.add_child(yard)
		YARD.add_stage(yard, Color.BLACK, yaw)
		_screen("Shipyard picture at %d" % yaw, yard)
		var lit := (yard.get_child(1) as Node3D).transform.basis.z
		_check(absf(rad_to_deg(atan2(lit.x, lit.z)) - yaw) < 0.01, "Shipyard picture at %d: the key keeps its own side" % yaw)
		yard.free()

	var c := Campaign.new()
	var host := Control.new()
	root.add_child(host)
	var art: Dictionary = FLEET.make(host, c, SHIP_ROW, Vector2i(320, 180))
	_check(art["installed"], "Fleet portrait: draws the fixture hull")
	_screen("Fleet portrait", art["viewport"])
	var podium := PODIUM.new()
	host.add_child(podium)
	podium.setup(c, SHIP_ROW, Color.ORANGE, true)
	_screen("Flagship podium", podium, "ThreeQuarterKey")
	var bay := PODIUM.new()
	host.add_child(bay)
	bay._init_bay({}, "max")
	_screen("Shipyard bay", bay, "BayKey")
	host.free()


func _map() -> void:
	var chart := MAP.new()
	root.add_child(chart)
	chart.set_process(false)
	_screen("Campaign map", chart, "MiniatureKey")
	_check(chart._mini_key.light_cull_mask == MAP.MINI_MASK, "Campaign map: the key still lights the miniatures only")
	# Linear grey in, linear grey shown, worked out apart from this code from Godot 4.7's tonemap.glsl.
	var agx: Vector4 = chart._agx_params(chart.env)
	for row in [[0.05, 0.0424], [0.18, 0.18], [1.0, 0.5970], [4.0, 0.8728], [12.0, 1.0]]:
		var got := MAP._agx_curve(row[0], agx)
		_check(absf(got - row[1]) < 0.001, "map AgX curve at %.2f shows %.4f (%.4f)" % [row[0], row[1], got])
	var began := Time.get_ticks_usec()
	for want: Color in [MAP.GS.MAP_EMBER, Color("#4f6480")]:
		var ink: Color = chart.for_screen(want)
		var s: Vector3 = MAP._shown(Vector3(MAP._lin(ink.r), MAP._lin(ink.g), MAP._lin(ink.b)), 1.0, agx,
			chart.env.adjustment_contrast, chart.env.adjustment_saturation)
		_check(s.distance_to(Vector3(want.r, want.g, want.b)) < 0.13, "map ink %s shows as %s" % [want.to_html(false), Color(s.x, s.y, s.z).to_html(false)])
	print("  two map inks solved in %.1f ms" % ((Time.get_ticks_usec() - began) / 1000.0))
	_check(chart.pale(0.72).a > chart.pale(0.25).a and chart.pale(0.72).a < 0.99, "map route shares stay apart and in reach")
	chart.free()


func _paint(extras := {}) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = "H7_23_hull"
	if not extras.is_empty():
		m.set_meta("extras", extras)
	return m


func _grain() -> void:
	_check(LOOK.LEGACY_GRAIN_BLEND > LOOK.GRAIN_BLEND, "a legacy hull blends its grain over a narrower band")
	var legacy := LOOK.hull(_paint(), "meridian") as BaseMaterial3D
	_check(legacy.detail_enabled and legacy.uv2_triplanar_sharpness == LOOK.LEGACY_GRAIN_BLEND, "legacy hull: the narrow blend")
	# A hull that asks for micro-materials nobody baked wears the plain grain, so it blends like a plain hull.
	LOOK._micro["hegemony"] = []
	var bare := LOOK.hull(_paint({"micro_lib": 1}), "meridian") as BaseMaterial3D
	_check(bare.uv2_triplanar_sharpness == LOOK.LEGACY_GRAIN_BLEND, "micro_lib 1 with no arrays baked: the narrow blend")
	LOOK._micro["hegemony"] = [Texture2DArray.new(), Texture2DArray.new()]
	var micro := LOOK.hull(_paint({"micro_lib": 1}), "meridian") as BaseMaterial3D
	LOOK._micro.clear()
	_check(micro.uv2_triplanar_sharpness == LOOK.GRAIN_BLEND and is_equal_approx(micro.normal_scale, legacy.normal_scale)
		and micro.uv2_scale == legacy.uv2_scale, "micro_lib 1: the soft blend, same grain size and depth")
	# A hull baked before this change holds 4.0 on disk. Loading it brings the new blend and leaves its bake valid.
	var baked := LOOK.bake_hull_material(_paint(), "meridian", 1.0) as BaseMaterial3D
	baked.uv2_triplanar_sharpness = LOOK.GRAIN_BLEND
	LOOK.ensure_ao_floor(baked)
	_check(baked.uv2_triplanar_sharpness == LOOK.LEGACY_GRAIN_BLEND and LOOK.is_hull_baked(baked, "meridian"), "older baked hull: updated at load, bake still valid")
