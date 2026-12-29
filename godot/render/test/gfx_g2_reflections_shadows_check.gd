extends SceneTree
# Issue 4978. Inspect the actual sky variants and stage resources without a screen readback.
const GUARD := preload("res://tools/ci/check_guard.gd")
const SKY := preload("res://world/world_sky.gd")
const WORLD := preload("res://world/world.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const YARD := preload("res://ui/campaign/shipyard_portrait.gd")
const FLEET := preload("res://ui/campaign/fleet_portrait.gd")
const SHIP := preload("res://render/ship_view.gd")
const BUILD := preload("res://render/build_assets.gd")
var failures := 0

class Campaign extends RefCounted:
	var HULLS := {"lead": {"cls": "Cruiser", "cp": 4}}
	func factionOfTpl(_tpl) -> String: return "meridian"


func _init() -> void:
	GUARD.arm(self, "gfx_g2_reflections_shadows_check")
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _battle() -> void:
	for code: String in [SKY.SKY, SKY.SKY_PREVIEW, SKY.PANORAMA_SKY]:
		var guard := code.find("if (AT_CUBEMAP_PASS && fleet_reflections) {")
		var call_at := code.find("studio_reflection(EYEDIR)")
		_check(guard >= 0 and call_at > guard and call_at < code.find("}", guard)
			and code.count("studio_reflection(") == 2, "only studio call is inside the cubemap branch")
	_check(SKY.SKY_PREVIEW.contains("float sky_space_gain = AT_CUBEMAP_PASS ? 1.0 : space_gain;")
		and SKY.SKY_PREVIEW.contains("COLOR = col * (AT_CUBEMAP_PASS ? 1.0 : visible_gain);"), "visible pass keeps its own gains")
	for tier: Array in [["max", Sky.RADIANCE_SIZE_512, 8192], ["high", Sky.RADIANCE_SIZE_256, 4096], ["low", Sky.RADIANCE_SIZE_128, 2048]]:
		var w := WORLD.new()
		root.add_child(w)
		w.quality = tier[0]
		w.setting = SKY.setting({"rock": "ice", "planet": 2}, "meridian", "open", false, 4978)
		var env := Environment.new()
		w._make_sky(env, false, true)
		_check(env.sky.radiance_size == tier[1] and BATTLE.sun_shadow_size(w.quality) == tier[2], w.quality + " radiance and shadows")
		_check(env.reflected_light_source == Environment.REFLECTION_SOURCE_SKY
			and w._sky_mat.get_shader_parameter("studio_enabled") == true
			and w._sky_mat.get_shader_parameter("studio_tint") == w.setting.c1, "studio uses the region's gas")
		w.free()


func _card(stage: Node, background: Color) -> Sky:
	var we := stage.find_children("*", "WorldEnvironment", true, false)[0] as WorldEnvironment
	var env := we.environment
	_check(env.background_mode == Environment.BG_COLOR and env.background_color == background, "flat card background")
	_check(env.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR
		and env.reflected_light_source == Environment.REFLECTION_SOURCE_SKY, "sky contributes only to reflections")
	_check(env.sky != null and env.sky.radiance_size == Sky.RADIANCE_SIZE_128 and env.sky.process_mode == Sky.PROCESS_MODE_QUALITY
		and env.sky.sky_material is PanoramaSkyMaterial, "static studio is ready for a one-frame capture")
	if env.sky == null or not env.sky.sky_material is PanoramaSkyMaterial: return null
	var strip := (env.sky.sky_material as PanoramaSkyMaterial).panorama as GradientTexture2D
	_check(strip != null and strip.gradient.sample(0.26).r > strip.gradient.sample(0.42).r
		and strip.gradient.sample(0.49).b > strip.gradient.sample(0.49).r,
		"bright deck band and cool rim")
	return env.sky


func _portraits() -> void:
	var yard := Node3D.new()
	root.add_child(yard)
	YARD.add_stage(yard, Color.BLACK, 34.0)
	var sky := _card(yard, Color.BLACK)
	var model := MeshInstance3D.new()
	model.mesh = BoxMesh.new()
	var fixture := PackedScene.new()
	fixture.pack(model)
	model.free()
	fixture.take_over_path("res://render/test/fixtures/g2_hull.tscn")
	SHIP._manifest = {"ships": {"lead": {"res": fixture.resource_path}}}
	var art := FLEET.make(yard, Campaign.new(), {"uid": "lead", "tpl": "lead"}, Vector2i(320, 180))
	_check(art.installed and _card(art.viewport, Color.TRANSPARENT) == sky, "Fleet shares the Shipyard cubemap")
	yard.free()
	YARD.clear_static()


func _run() -> void:
	_battle()
	_portraits()
	var mat := StandardMaterial3D.new()
	for role: Array in [["hull", 4096, 2048], ["parts", 2048, 2048], ["glow", 1024, 1024], ["inside", 1024, 1024]]:
		mat.resource_name = "V17_37_" + role[0] + ".001"
		_check(BUILD.ship_map_cap(mat, "orm_texture") == role[1] and BUILD.ship_map_cap(mat, "emission_texture") == role[2],
			mat.resource_name + " ORM and emission")
	print("GFX G2 reflections and shadows failures=", failures)
	quit(1 if failures else 0)
