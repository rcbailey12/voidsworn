extends SceneTree
# Issue 4977 (GFX-FULL-GO PR G1): metal and gloss on painted hulls.
#   filter    the project asks for 16x anisotropic texture filtering
#   paint     an authored hull keeps its metal and AO light and takes the authored specular; a legacy hull draws as before
#   bake      a hull baked under the old contract is dressed again, never reused
#   ssr       all five metal and glass fleets reflect on Max at 64 steps, at half and full resolution; Chorus, High and Low never
#   limiter   Max uses the engine's own roughness limiter, the same as High
#   wrapper   one changed switch or value gives a new wrapper that holds it, and changing it back gives the first look again
#   coat      Glasswright glass and pearl take the coat, matte faces none, and a legacy hull keeps its old cutoff
# Every expected number is written out here, never worked out from the tables in render/look.gd. Needs no built hulls and no GPU.
# Run: godot --headless --path godot --script res://render/test/gfx_g1_material_filter_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const PROBE := preload("res://tools/ci/vertex_probe.gd")
const LOOK := preload("res://render/look.gd")
const SURF := preload("res://render/look_hull_surface.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const FILTER := "rendering/textures/default_filters/anisotropic_filtering_level"
const HALF := "rendering/environment/screen_space_reflection/half_size"
const LIMITER := "rendering/anti_aliasing/screen_space_roughness_limiter/"
# For paint with metal 1 and specular 0.5: [authored specular, the faction's own AO light, legacy metal, specular and AO light]
const PAINT := {
	"sunward": [0.45, 0.50, 1.0, 0.33, 0.72],
	"meridian": [0.45, 0.55, 1.0, 0.36, 0.60],
	"hullbreakers": [0.45, 0.45, 1.0, 0.37, 0.62],
	"glasswrights": [0.50, 0.20, 0.24, 0.072, 0.55],
	"eclipse": [0.45, 0.40, 0.70, 0.325, 0.72],
	"chorus": [0.33, 0.35, 1.0, 0.33, 0.68],
}
# [field, new value, the shader value it must reach, that value]. The faction's own coat covers the native one: no value to read.
const SWITCHES := [
	["rim_enabled", false, "hull_rim", 0.0],
	["rim_tint", 0.77, "hull_rim_tint", 0.77],
	["anisotropy_enabled", false, "hull_aniso", 0.0],
	["anisotropy", 0.25, "hull_aniso", 0.25],
	["backlight_enabled", false, "hull_back", Color(0, 0, 0)],
	["backlight", Color(0.1, 0.2, 0.3), "hull_back", Color(0.1, 0.2, 0.3)],
	["clearcoat_enabled", false, "", null],
	["clearcoat", 0.9, "", null],
	["clearcoat_roughness", 0.9, "", null],
]

var failures := 0


func _init() -> void:
	GUARD.arm(self, "gfx_g1_material_filter_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	failures += int(not ok)


func _paint(extras: Dictionary, name := "H7_23_hull") -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = name
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.metallic = 1.0
	if not extras.is_empty():
		m.set_meta("extras", extras)
	return m


func _dress(faction: String, extras: Dictionary, name := "H7_23_hull") -> BaseMaterial3D:
	return LOOK.hull(_paint(extras, name), faction, true) as BaseMaterial3D


func _draws(m: BaseMaterial3D, metal: float, spec: float, ao: float) -> bool:
	return is_equal_approx(m.metallic, metal) and is_equal_approx(m.metallic_specular, spec) and is_equal_approx(m.ao_light_affect, ao)


func _check_paint() -> void:
	for faction: String in PAINT:
		var want: Array = PAINT[faction]
		var own := _dress(faction, {"authored_look": 1, "ao_light": 0.25})
		_check(_draws(own, 1.0, want[0], 0.25), "%s authored: metal 1, specular %.2f, AO light 0.25 (got %.3f, %.3f, %.3f)" % [
			faction, want[0], own.metallic, own.metallic_specular, own.ao_light_affect])
		_check(_draws(_dress(faction, {"authored_look": 1}), 1.0, want[0], want[1]),
			"%s authored with no AO light: the faction's own, no floor" % faction)
		var old := _dress(faction, {"authored_look": 0, "ao_light": 0.25})
		_check(_draws(old, want[2], want[3], want[4]), "%s legacy: as before (got %.3f, %.3f, %.3f)" % [
			faction, old.metallic, old.metallic_specular, old.ao_light_affect])
	var baked := LOOK.bake_hull_material(_paint({"authored_look": 1}), "glasswrights") as BaseMaterial3D
	_check(LOOK.is_hull_baked(baked, "glasswrights") and _draws(baked, 1.0, 0.50, 0.20), "a new bake holds the authored numbers")
	baked.metallic = 0.60   # what a bake left on the hull before issue 4977
	baked.metallic_specular = 0.12
	baked.set_meta("look_baked_ver", 1)
	_check(_draws(LOOK.hull(baked, "glasswrights", true) as BaseMaterial3D, 1.0, 0.50, 0.20), "a hull with an old bake is dressed again")


func _check_ssr() -> void:
	OS.unset_environment("VS_BATTLE_SSR")
	var windowed := func() -> String: return "Windows"
	var forward_plus := func() -> String: return "forward_plus"
	var shipped = ProjectSettings.get_setting(HALF, true)
	_check(shipped == true, "half resolution stays the default")
	for half: bool in [true, false]:
		ProjectSettings.set_setting(HALF, half)
		for faction: String in PAINT:
			var ok := true
			for quality: String in ["max", "high", "low"]:
				for view: Array in [[false, false], [true, false], [true, true]]:   # Cinema, close to the ships
					var env := Environment.new()
					LOOK.battle_ssr(env, quality, [{"fac": faction}], view[0], view[1], windowed, forward_plus)
					var want := quality == "max" and faction != "chorus"
					ok = ok and env.ssr_enabled == want and (env.ssr_max_steps == 64 or not want)
			_check(ok, "half_size %s, %s: %s" % [half, faction, "no SSR" if faction == "chorus" else "SSR at 64 steps on Max only, at any zoom"])
	ProjectSettings.set_setting(HALF, shipped)


func _holds(got: Variant, want: Variant) -> bool:   # an unset uniform reads null and draws as zero
	if want is Color:
		return (Color(0, 0, 0) if got == null else got as Color).is_equal_approx(want)
	return is_equal_approx(0.0 if got == null else float(got), want)


func _check_wrapper() -> void:
	var src := _dress("meridian", {"authored_look": 1})
	for pair: Array in [["anisotropy_enabled", true], ["anisotropy", 0.5], ["backlight_enabled", true], ["backlight", Color(0.4, 0.1, 0.1)],
			["clearcoat_enabled", true], ["clearcoat", 0.3], ["clearcoat_roughness", 0.2]]:
		src.set(pair[0], pair[1])
	var first := SURF.wrap(src) as ShaderMaterial   # held to the end, so a stale match would find it alive
	_check(first != null and SURF.wrap(src) == first, "unchanged paint keeps its one wrapper")
	if first == null:
		return
	for row: Array in SWITCHES:
		var was: Variant = src.get(row[0])
		src.set(row[0], row[1])
		var next := SURF.wrap(src) as ShaderMaterial
		var ok: bool = next != first and (row[2] == "" or _holds(next.get_shader_parameter(row[2]), row[3])) \
			and next.shader.code.contains("ANISOTROPY =") == src.anisotropy_enabled
		src.set(row[0], was)
		var back := SURF.wrap(src) as ShaderMaterial
		ok = ok and back != next and back.shader.code == first.shader.code
		for name: String in ["hull_rim", "hull_rim_tint", "hull_aniso", "hull_back", "hull_coat", "hull_coat_rough"]:
			ok = ok and back.get_shader_parameter(name) == first.get_shader_parameter(name)
		_check(ok, "%s alone makes a new wrapper, and changing it back gives the first look" % row[0])


# The live shader's own coat mask on an open, unworn, non-metal face, run on the CPU.
func _coat(worn: Material, rough: float) -> float:
	return PROBE.new(worn as ShaderMaterial, {})._call("hull_coat_mask", [rough, 1.0, 0.0, 0.0])


func _check_coat() -> void:
	var src := _dress("glasswrights", {}, "I8_37_hull")
	var legacy := SURF.wrap(src)
	_check(_coat(legacy, 0.20) == 1.0 and _coat(legacy, 0.35) == 0.0, "legacy Glasswright: the old cutoff, gone by 0.32")
	src.set_meta("extras", {"authored_look": 0})
	_check(SURF.wrap(src) == legacy, "authored_look 0 and no mark at all are one legacy hull, with one wrapper")
	src.set_meta("extras", {"authored_look": 1})
	var painted := SURF.wrap(src)
	_check(painted != legacy, "a hull that becomes authored gets a new wrapper")
	_check(_coat(painted, 0.20) == 1.0 and _coat(painted, 0.35) > 0.5 and _coat(painted, 0.46) > 0.0,
		"authored glass wears the whole coat and pearl a share")
	_check(_coat(painted, 0.51) == 0.0 and _coat(painted, 0.60) == 0.0 and _coat(painted, 0.75) == 0.0, "authored matte faces wear none")


func _run() -> void:
	LOOK.v2_force = 1
	_check(ProjectSettings.get_setting(FILTER, 2) == 4, "16x anisotropic texture filtering")
	_check(is_equal_approx(LOOK.ROUGHNESS_LIMITER_AMOUNT, 0.25) and is_equal_approx(LOOK.ROUGHNESS_LIMITER_LIMIT, 0.18)
		and is_equal_approx(ProjectSettings.get_setting(LIMITER + "amount", 0.25), 0.25)
		and is_equal_approx(ProjectSettings.get_setting(LIMITER + "limit", 0.18), 0.18), "Max and High share the engine's roughness limiter")
	_check_paint()
	_check_ssr()
	_check_wrapper()
	_check_coat()
	LOOK.v2_force = -1
	STATIC_CACHES.clear_all()
	print("GFX G1 MATERIAL FILTER " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures else 0)
