extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3065 (R554): the trim + mask pilot surface, end to end without a built ship. Writes a tiny pilot set into user://
# (a per-ship mask and a two-layer faction trim, as tools/blender/kits/shared/trim_mask.py writes them), then checks:
#   - look.gd's one hook turns a surface marked trim_pilot into the pilot ShaderMaterial, with its maps, the faction's trim
#     array (one GPU copy for two ships of the faction), its light numbers and the look metas the rim light reads;
#   - a surface without the mark is untouched (every installed ship);
#   - a pilot surface with no trim set falls back to its own plain maps, never to a blank surface;
#   - fx/fx_hull.gd damage_material() takes the pilot shader as its base: the wound code and the pilot code are both in it.
#   godot --headless --path godot --script res://render/test/trim_mask_check.gd

const LOOK := preload("res://render/look.gd")
const TM := preload("res://render/trim_mask_material.gd")
const FXH := preload("res://fx/fx_hull.gd")

var fails := 0


func _ok(cond: bool, what: String) -> void:
	if cond:
		print("PASS " + what)
	else:
		fails += 1
		print("FAIL " + what)


func _png(path: String, size: int, c: Color) -> void:
	var img := Image.create(size, size, true, Image.FORMAT_RGBA8)
	img.fill(c)
	# a flat input map for the check (not a picture anyone reviews), written as bytes
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(img.save_png_to_buffer())
	f.close()


func _tex(c: Color) -> ImageTexture:
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(c)
	return ImageTexture.create_from_image(img)


func _pilot(folder: String, aux: String) -> ORMMaterial3D:
	var m := ORMMaterial3D.new()
	m.resource_name = "X_hull"
	m.albedo_texture = _tex(Color(0.2, 0.2, 0.2))
	m.orm_texture = _tex(Color(1.0, 0.5, 0.5))
	m.normal_enabled = true
	m.normal_texture = _tex(Color(0.5, 0.5, 1.0))
	m.set_meta("extras", {"trim_pilot": 1, "trim_faction": "voidsworn", "trim_atlas": "hull", "trim_aux": aux,
		"trim_length": 14.5, "authored_look": 1, "rim": 0.09, "rim_tint": 0.2, "rim_soft": 1})
	m.set_meta("trim_dir", folder)
	return m


func _init() -> void:
	GUARD.arm(self, "trim_mask_check")  # issue 632: a SCRIPT ERROR or a stuck run ends the check, never waits
	var folder := ProjectSettings.globalize_path("user://trim_mask_check")
	DirAccess.make_dir_recursive_absolute(folder)
	_png(folder.path_join("X_aux.png"), 16, Color(0.3, 0.5, 0.0, 1.0))
	_png(folder.path_join("Y_aux.png"), 16, Color(0.1, 0.2, 0.0, 1.0))
	_png(folder.path_join("trim_voidsworn_grain.png"), 32, Color(0.5, 0.5, 0.0, 0.5))
	_png(folder.path_join("trim_voidsworn_chips.png"), 32, Color(0.5, 0.5, 0.6, 0.5))
	var recipe := {"version": 1, "faction": "voidsworn", "res": 32, "layers": ["grain", "chips"],
		"files": {"grain": "trim_voidsworn_grain.png", "chips": "trim_voidsworn_chips.png"},
		"roles": {"grain": {"slot": "d1", "layer": 0, "size": 0.5, "normal": 0.5, "tone": 0.06, "rough": 0.1},
			"chips": {"slot": "chip", "layer": 1, "size": 0.6, "normal": 0.35, "soft": 0.04}},
		"plates": true, "kmax": 32.0, "emission_strength": 0.0,
		"wear": {"on": true, "bare": [0.4, 0.38, 0.35], "bare_roughness": 0.16, "metal_gain": null}}
	var f := FileAccess.open(folder.path_join("trim_voidsworn.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(recipe))
	f.close()
	TM.clear_static()

	var src := _pilot(folder, "X_aux.png")
	_ok(TM.is_pilot(src), "a surface marked trim_pilot is a pilot surface")
	var made := LOOK.hull(src, "voidsworn", true)
	_ok(made is ShaderMaterial, "look.gd turns the pilot surface into the pilot shader")
	if made is ShaderMaterial:
		var m := made as ShaderMaterial
		_ok(m.shader == TM.shader(), "it uses the one pilot shader")
		_ok(m.get_shader_parameter("tm_aux") is Texture2D, "its mask is bound")
		_ok(m.get_shader_parameter("tm_tint") == src.albedo_texture and m.get_shader_parameter("tm_orm") == src.orm_texture
			and m.get_shader_parameter("tm_normal") == src.normal_texture, "its tint, ORM and normal are the glTF surface's own maps")
		var arr = m.get_shader_parameter("tm_trim")
		_ok(arr is Texture2DArray and (arr as Texture2DArray).get_layers() == 2, "the faction trim is one two-layer array")
		var d1: Vector4 = m.get_shader_parameter("tm_d1")
		_ok(d1.x == 0.0 and is_equal_approx(d1.y, 0.5), "the grain slot reads layer 0 at 0.5 m")
		_ok(m.get_shader_parameter("tm_wear_on") == true and is_equal_approx(float(m.get_shader_parameter("tm_bare_rough")), 0.16),
			"the stack's wear numbers reach the shader")
		var twin := src.duplicate() as BaseMaterial3D
		var tex: Dictionary = (src.get_meta("extras") as Dictionary).duplicate()
		tex.erase("trim_pilot")
		twin.set_meta("extras", tex)
		var look := LOOK.hull(twin, "voidsworn", true) as BaseMaterial3D
		_ok(look != null and is_equal_approx(float(m.get_shader_parameter("tm_rim")), look.rim)
			and (m.get_shader_parameter("tm_albedo_k") as Color).is_equal_approx(look.albedo_color)
			and is_equal_approx(float(m.get_shader_parameter("tm_spec")), look.metallic_specular)
			and is_equal_approx(float(m.get_shader_parameter("tm_ao_light")), look.ao_light_affect),
			"the pilot takes the plain look's own light numbers (rim, albedo lift, specular, AO light)")
		_ok(str(m.get_meta("look_hull", "")) == "voidsworn" and m.has_meta("look_rim_soft"), "the rim light finds it (look_hull, rim soft)")
		var second := LOOK.hull(_pilot(folder, "Y_aux.png"), "voidsworn", true) as ShaderMaterial
		_ok(second != null and second.get_shader_parameter("tm_trim") == arr, "a second ship of the faction shares the trim array")
		var other := folder.path_join("other_ship")
		DirAccess.make_dir_recursive_absolute(other)
		for fn in ["Y_aux.png", "trim_voidsworn.json", "trim_voidsworn_grain.png", "trim_voidsworn_chips.png"]:
			DirAccess.copy_absolute(folder.path_join(fn), other.path_join(fn))
		var third := LOOK.hull(_pilot(other, "Y_aux.png"), "voidsworn", true) as ShaderMaterial
		_ok(third != null and third.get_shader_parameter("tm_trim") == arr,
			"a ship exported to another folder with the same trim set shares the one array (Artoo on PR 3092)")
		_ok(second != null and second.get_shader_parameter("tm_aux") != m.get_shader_parameter("tm_aux"), "each ship keeps its own mask")
		_ok(LOOK.hull(m, "voidsworn") == m, "a finished pilot surface passes through look.gd unchanged")
		var dmg := FXH.damage_material(m, Transform3D.IDENTITY, {}, 14.5)
		var code := dmg.shader.code if dmg != null and dmg.shader != null else ""
		_ok(code.contains("tm_tint") and code.contains("fx_soot") and code.contains("fx_hull_p"),
			"fx_hull.gd builds the wound shader on top of the pilot shader")
		_ok(dmg != null and dmg.get_shader_parameter("tm_trim") == arr, "the wounded surface keeps the trim")
	var bare := StandardMaterial3D.new()
	bare.set_meta("extras", {"trim_pilot": 1, "trim_aux": "V16_37_parts_aux.png"})
	_ok(TM.folder_of(bare) == "res://assets/ships/V16_37", "a pilot surface from the game's ship cache finds its install folder")
	var plain := StandardMaterial3D.new()
	_ok(not TM.is_pilot(plain) and LOOK.hull(plain, "voidsworn", true) is BaseMaterial3D, "an installed ship's surface is untouched")
	var lost := _pilot(folder.path_join("missing"), "X_aux.png")
	var back := LOOK.hull(lost, "voidsworn", true)
	_ok(back is BaseMaterial3D and back.has_meta("look_hull"), "a pilot surface without its trim set takes the plain hull look with its own maps")
	_ok(TM.SHADER_CODE.contains("void vertex()") and TM.SHADER_CODE.contains("void fragment()")
		and not TM.SHADER_CODE.contains(" fx_"), "the pilot shader leaves the fx_ names to the damage code")
	print("trim_mask_check: %d failed" % fails)
	quit(1 if fails > 0 else 0)
