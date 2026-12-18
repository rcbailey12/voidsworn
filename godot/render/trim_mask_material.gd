extends RefCounted
# Trim sheet + mask pilot (issue 3065, R554): the one shader that shades a pilot ship's atlas surfaces from its small per-ship
# maps and its faction's shared trim set (tools/blender/kits/shared/trim_mask.py writes both; tools/recipe/trim_mask_pilot.py
# exports the pilot side copies of V16_37 and I15_11). Nothing here runs for any other ship: look.gd calls material() only for
# a surface whose glTF extras say trim_pilot, and only pilot exports carry that mark.
#
# Per surface (the glTF material's own maps, the stack's UVs):
#   albedo  the tint (the stack's colour with its trim and edge wear left out)
#   ORM     occlusion, roughness and metal before edge wear
#   normal  the stack's macro relief
#   aux     <code>[_parts]_aux.png beside the glb: R edge wear, G plate id (or the second detail weight), B emission over albedo
#           / kmax, A detail weight
# Per faction: trim_<faction>.json and its tileable layers, one Texture2DArray shared by every ship of the faction, sampled by
# box projection in metres (the hull's own position times its class length), so the fine detail has the same size and
# sharpness on every hull and wreck piece that keeps the hull's vertices.
#
# The damage path: fx/fx_hull.gd damage_material() takes a ShaderMaterial source as its base and injects its wound code into
# this shader's vertex() and fragment() (its names all start fx_; this shader's start tm_), so pilot hulls take wounds, soot,
# the torn lip and the back-face section colour with no change to fx_hull.gd.

const SHADER_CODE := """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx, fog_disabled;

uniform sampler2D tm_tint : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D tm_orm : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D tm_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D tm_aux : hint_default_black, filter_linear_mipmap_anisotropic;
uniform sampler2DArray tm_trim : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tm_length = 14.5;           // the hull's class length: its own units (one ship length) to metres
uniform bool tm_plates = false;           // aux G is a plate id: each plate's fine detail is shifted its own way
// the detail slots: x layer (-1 off), y tile size in metres, z normal strength, w tone (A layer) or amount
uniform vec4 tm_d1 = vec4(-1.0, 1.0, 0.0, 0.0);    // weighted by aux A (Sunward grain, Glasswright pearl ripple)
uniform float tm_d1_rough = 0.0;
uniform vec4 tm_d2 = vec4(-1.0, 1.0, 0.0, 0.0);    // weighted by aux G when tm_plates is off (Glasswright hammered glass)
uniform float tm_d2_rough = 0.0;
uniform vec4 tm_scuff = vec4(-1.0, 1.0, 0.0, 0.0); // w the stack's scuff amount
uniform float tm_scuff_rough = 0.0;
uniform bool tm_scuff_edges = false;
uniform vec4 tm_rivet = vec4(-1.0, 1.0, 0.0, 0.0); // w the stack's rivet amount
uniform vec4 tm_chip = vec4(-1.0, 1.0, 0.0, 0.0);  // w the chip edge's softness
uniform bool tm_wear_on = false;
uniform vec3 tm_bare = vec3(0.3);
uniform float tm_bare_rough = -1.0;       // below 0: the stack's coat path (roughness falls by 0.3, metal gains 0.6)
uniform float tm_emit = 0.0;              // kmax x the stack's emissive strength x the game's faction glow gain
// the plain look's own numbers for this surface (look.gd hull() on the same material without the pilot mark), so a pilot hull
// takes the same light as every other hull: albedo lift, metal and roughness gains, specular, coat, AO light, rim
uniform vec4 tm_albedo_k : source_color = vec4(1.0);
uniform float tm_metal_k = 1.0;
uniform float tm_rough_k = 1.0;
uniform float tm_spec = 0.5;
uniform float tm_coat = 0.0;
uniform float tm_coat_rough = 0.5;
uniform float tm_ao_light = 0.35;
uniform float tm_rim = 0.0;
uniform float tm_rim_tint = 0.0;
// a death's wreck piece carries its vertices in the dying ship's pose (the death code's wreck surface step); these take them back to
// the part's own space, so the box projection keeps its metres on every piece (the same three names as the hull damage shader's EXTERIOR)
uniform mat4 wreck_to_part;
uniform mat3 wreck_normal_to_part;
uniform bool wreck_part_space = false;
// the plain look's glow gain (look.gd emission_energy_multiplier): EMISSION / hull_emission_energy is the pane dye the death
// power-down reads for the Glasswright pigment and fracture web (the death power-down material; tm_dye is its hull_emission)
uniform float hull_emission_energy = 1.0;

varying vec3 tm_p;
varying vec3 tm_n;

void vertex() {
	vec3 v = VERTEX;
	vec3 n = NORMAL;
	if (wreck_part_space) {
		v = (wreck_to_part * vec4(VERTEX, 1.0)).xyz;
		n = normalize(wreck_normal_to_part * NORMAL);
	}
	tm_p = v * tm_length;
	tm_n = n;
}

// the glow dye at uv (what the plain hull's emission map holds): tint x mask x kmax, in the plain look's units
vec3 tm_dye(vec2 uv, vec2 dx, vec2 dy) {
	return textureGrad(tm_tint, uv, dx, dy).rgb * textureGrad(tm_aux, uv, dx, dy).b * tm_emit / max(hull_emission_energy, 0.0001);
}

vec3 tm_weights(vec3 n) {
	vec3 w = pow(abs(n), vec3(4.0));
	return w / max(w.x + w.y + w.z, 1e-5);
}

// one trim layer by box projection: rgba blended over the three planes; grad gets the layer's detail normal as an object-space
// tilt (x, y of the tile's normal along that plane's two axes)
vec4 tm_tri(float layer, float size, vec3 p, vec3 w, inout vec3 grad, float k) {
	vec4 x = texture(tm_trim, vec3(p.yz / size, layer));
	vec4 y = texture(tm_trim, vec3(p.xz / size, layer));
	vec4 z = texture(tm_trim, vec3(p.xy / size, layer));
	vec2 nx = x.rg * 2.0 - 1.0;
	vec2 ny = y.rg * 2.0 - 1.0;
	vec2 nz = z.rg * 2.0 - 1.0;
	grad += k * (w.x * vec3(0.0, nx.x, nx.y) + w.y * vec3(ny.x, 0.0, ny.y) + w.z * vec3(nz.x, nz.y, 0.0));
	return x * w.x + y * w.y + z * w.z;
}

vec3 tm_plate_shift(float plate) {
	return fract(vec3(plate * 91.73, plate * 53.31, plate * 27.19)) * 7.0;
}

void fragment() {
	vec3 col = texture(tm_tint, UV).rgb;
	vec3 tint = col;
	vec3 orm = texture(tm_orm, UV).rgb;
	vec4 aux = texture(tm_aux, UV);
	float rough = orm.g;
	float metal = orm.b;
	vec3 n = normalize(tm_n);
	vec3 w = tm_weights(n);
	vec3 p = tm_p + (tm_plates ? tm_plate_shift(aux.g) : vec3(0.0));
	vec3 grad = vec3(0.0);
	float detail = aux.a;
	if (tm_d1.x >= 0.0) {
		vec4 g = tm_tri(tm_d1.x, tm_d1.y, p, w, grad, tm_d1.z * detail);
		col *= 1.0 + (g.a - 0.5) * 2.0 * tm_d1.w * detail;
		rough += (g.a - 0.5) * tm_d1_rough * detail;
	}
	if (tm_d2.x >= 0.0 && !tm_plates) {
		vec4 g = tm_tri(tm_d2.x, tm_d2.y, p, w, grad, tm_d2.z * aux.g);
		col *= 1.0 + (g.a - 0.5) * 2.0 * tm_d2.w * aux.g;
		rough += (g.a - 0.5) * tm_d2_rough * aux.g;
	}
	float wear = aux.r;
	if (tm_scuff.x >= 0.0) {
		vec3 sg = vec3(0.0);
		float s = tm_tri(tm_scuff.x, tm_scuff.y, p, w, sg, 1.0).b * tm_scuff.w * detail;
		if (tm_scuff_edges) { s *= smoothstep(0.0, 0.2, wear); }
		col = mix(col, tm_bare, s * 0.55);
		rough += s * tm_scuff_rough;
		grad += sg * s * tm_scuff.z;
	}
	if (tm_rivet.x >= 0.0 && tm_rivet.w > 0.0) {
		vec3 rg = vec3(0.0);
		vec4 r = tm_tri(tm_rivet.x, tm_rivet.y, p, w, rg, 1.0);
		float rv = r.b * tm_rivet.w * detail;
		col = mix(col, col * 0.45 * (0.6 + 0.8 * r.a), rv * 0.6);
		grad += rg * rv * tm_rivet.z;
	}
	if (tm_wear_on) {
		if (tm_chip.x >= 0.0) {
			// the edge wear breaks through in hard-edged flakes: a texel is bare where its wear passes the chip field, so the
			// share of bare metal stays the stack's and only its edge sharpens
			vec3 cg = vec3(0.0);
			float c = smoothstep(0.15, 0.85, tm_tri(tm_chip.x, tm_chip.y, p, w, cg, 1.0).b);
			float bare = smoothstep(c - tm_chip.w, c + tm_chip.w, wear);
			grad -= cg * bare * tm_chip.z;
			wear = bare * smoothstep(0.0, 0.04, wear);
		}
		col = mix(col, tm_bare, wear);
		if (tm_bare_rough >= 0.0) {
			rough = mix(rough, tm_bare_rough, wear);
			metal = mix(metal, 1.0, wear);
		} else {
			rough -= wear * 0.3;
			metal += wear * 0.6;
		}
	}
	// the macro normal (tangent space) with the trim's fine tilt laid over it
	vec3 nm = texture(tm_normal, UV).xyz * 2.0 - 1.0;
	if (wreck_part_space) {
		// the tilt was worked in part space; turn it back into the piece's pose with the pose's own scale. On the intact hull,
		// MODEL_MATRIX carries the ship's fit scale (ship_view _fit, about 14.5 on a cruiser) and the tilt rides it; a death
		// piece has that pose baked into its vertices and a unit-scale node, so the pose's scale must come back here, or the
		// piece's relief is about 14.5 times flatter than the hull it broke from (Neon look r3 on issue 3065). transpose of
		// wreck_normal_to_part is the pose's own basis, scale included: piece and hull tilt the same.
		grad = transpose(wreck_normal_to_part) * grad;
	}
	vec3 gv = mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX) * grad;
	nm.xy += vec2(dot(gv, TANGENT), dot(gv, BINORMAL));
	NORMAL_MAP = normalize(nm) * 0.5 + 0.5;
	ALBEDO = col * tm_albedo_k.rgb;
	ROUGHNESS = clamp(rough * tm_rough_k, 0.05, 1.0);
	METALLIC = clamp(metal * tm_metal_k, 0.0, 1.0);
	SPECULAR = tm_spec;
	CLEARCOAT = tm_coat;
	CLEARCOAT_ROUGHNESS = tm_coat_rough;
	AO = orm.r;
	AO_LIGHT_AFFECT = tm_ao_light;
	EMISSION = tint * aux.b * tm_emit;
	RIM = tm_rim;
	RIM_TINT = tm_rim_tint;
}
"""

static var _shader: Shader = null
static var _textures := {}   # path -> Texture2D, one GPU copy per map
static var _trims := {}      # trim json path, and faction + content key -> [Texture2DArray, recipe]


static func is_pilot(mat: Material) -> bool:
	if mat == null or not mat.has_meta("extras"):
		return false
	var ex = mat.get_meta("extras")
	return ex is Dictionary and int((ex as Dictionary).get("trim_pilot", 0)) >= 1


# A pilot surface whose mask and faction trim set are both found (look.gd's hook asks this first, so a pilot surface whose
# files are missing takes the plain hull path with its own maps, never a blank surface).
static func usable(mat: Material) -> bool:
	if not is_pilot(mat):
		return false
	if mat is ShaderMaterial:
		return mat.has_meta("look_hull")
	var ex: Dictionary = mat.get_meta("extras", {})
	var folder := folder_of(mat)
	if folder == "" or str(ex.get("trim_aux", "")) == "" or not FileAccess.file_exists(folder.path_join(str(ex["trim_aux"]))):
		push_warning("trim pilot: %s takes its plain maps (no mask beside it in '%s')" % [mat.resource_name, folder])
		return false
	return not trim_set(folder, str(ex.get("trim_faction", ""))).is_empty()


# Where a pilot surface's masks and trim set sit: the folder its loader named (prepare), else the ship's install folder
# res://assets/ships/<code>/, the code read from its mask's name (<code>_aux.png, <code>_parts_aux.png), which is where the
# game's ship cache (render/build_assets.gd) found the glb.
static func folder_of(mat: Material) -> String:
	var folder := str(mat.get_meta("trim_dir", ""))
	if folder != "":
		return folder
	var ex: Dictionary = mat.get_meta("extras", {})
	var code := str(ex.get("trim_aux", "")).trim_suffix("_parts_aux.png").trim_suffix("_aux.png")
	return "res://assets/ships".path_join(code) if code != "" and not code.ends_with(".png") else ""


# The loader of a pilot glb tells its materials where the glb's folder is (the aux maps and the trim set sit beside it).
static func prepare(root: Node, folder: String) -> int:
	var n := 0
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var mesh := (mi as MeshInstance3D).mesh
		if mesh == null:
			continue
		for si in mesh.get_surface_count():
			var m := mesh.surface_get_material(si)
			if is_pilot(m):
				m.set_meta("trim_dir", folder)
				n += 1
	return n


# The scale the shader's tilt rides on one drawn surface (what fragment() multiplies the trim tilt by before it turns into
# view space): the node's world scale, times the pose's scale on a death piece whose vertices carry the pose. An intact hull
# and its wreck pieces must give the same number (trim_relief_probe.gd logs both; trim_fragments_check.gd pins it).
static func tilt_scale(mi: Node3D, mat: ShaderMaterial) -> float:
	var s := (mi.global_transform if mi.is_inside_tree() else mi.transform).basis.x.length()
	if mat != null and mat.get_shader_parameter("wreck_part_space") == true:
		var w = mat.get_shader_parameter("wreck_normal_to_part")
		if w is Basis:
			s *= (w as Basis).transposed().x.length()
	return s


# A flying scrap plate painted from a pilot hull (fx/layers/pilot.gd: the authored Sunward plates and Glasswright shards)
# has its vertices in its own card space at a small node scale, so the box projection and the tilt would run in card units:
# detail the wrong size and about ten times flatter than the hull it came from. This gives each trim surface of the plate the
# hull's part space at the moment it is thrown (the same three uniforms a death piece takes), so its fine detail keeps the
# hull's metres and relief. part_global: the hull mesh's global transform. Returns how many surfaces it set.
static func adopt_part_space(node: MeshInstance3D, part_global: Transform3D) -> int:
	if node == null or node.mesh == null or not node.is_inside_tree():
		return 0
	var to_part := part_global.affine_inverse() * node.global_transform
	if not is_finite(to_part.basis.determinant()) or is_zero_approx(to_part.basis.determinant()):
		return 0
	var n := 0
	for si in node.mesh.get_surface_count():
		var mat := node.get_active_material(si) as ShaderMaterial
		if mat == null or mat.shader == null or not mat.shader.code.contains("vec3 tm_dye(") or not mat.shader.code.contains("uniform bool wreck_part_space"):
			continue
		if mat.get_shader_parameter("wreck_part_space") == true:
			continue
		var own := mat.duplicate() as ShaderMaterial   # plates can share one prepared skin; each gets its own frame
		own.set_shader_parameter("wreck_part_space", true)
		own.set_shader_parameter("wreck_to_part", to_part)
		own.set_shader_parameter("wreck_normal_to_part", to_part.affine_inverse().basis.transposed())
		node.set_surface_override_material(si, own)
		n += 1
	return n


# The global transform of a ship's first drawn trim pilot surface (its part space), or null when it has none.
static func part_frame(meshes: Array) -> Variant:
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi == null or not is_instance_valid(mi) or not mi.is_inside_tree() or mi.mesh == null:
			continue
		for si in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(si) as ShaderMaterial
			if mat != null and mat.shader != null and mat.shader.code.contains("vec3 tm_dye("):
				return mi.global_transform
	return null


static func shader() -> Shader:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER_CODE
	return _shader


static func clear_static() -> void:
	_textures.clear()
	_trims.clear()
	_shader = null


static func _tex(path: String, normal := false) -> Texture2D:
	if _textures.has(path):
		return _textures[path]
	var img := _image(path)
	if img == null or img.is_empty():
		push_warning("trim pilot: map not read: " + path)
		return null
	var t := ImageTexture.create_from_image(compressed(img, normal))
	_textures[path] = t
	return t


# As render/build_assets.gd compresses the ship maps: mipmaps, BC7 colour (S3TC where BC7 is missing), BC5 normals.
static func compressed(img: Image, normal := false) -> Image:
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	if normal:
		img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_NORMAL)
	elif img.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_GENERIC) != OK:
		img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC)
	return img


# A map beside a pilot glb. Under res:// the imported resource is read first, so a packed build (which carries imported
# textures, not the source PNGs) finds the same pixels; a plain folder (side copies, probes) reads the file itself.
static func _image(path: String) -> Image:
	if path.begins_with("res://") and ResourceLoader.exists(path):
		var t := load(path) as Texture2D
		if t != null:
			return t.get_image()
	return Image.load_from_file(path) if FileAccess.file_exists(path) else null


# One array per faction trim CONTENT, not per folder (Artoo on PR 3092): two ships of a faction exported to two folders
# with the same trim set share one GPU copy. The key is the faction, the recipe text and each layer file's md5; a folder
# whose trim differs gets its own array.
static func trim_set(folder: String, faction: String) -> Array:
	var jp := folder.path_join("trim_%s.json" % faction)
	if _trims.has(jp):
		return _trims[jp]
	if not FileAccess.file_exists(jp):
		push_warning("trim pilot: no trim set " + jp)
		return []
	var text := FileAccess.get_file_as_string(jp)
	var recipe = JSON.parse_string(text)
	if not (recipe is Dictionary):
		return []
	# a packed build has no source PNG to hash (get_md5 gives ""), so that layer is read and its pixels hashed instead
	var key := faction + ":" + text.md5_text()
	var read := {}
	for k in recipe.get("layers", []):
		var lp := folder.path_join(str(recipe["files"][k]))
		var md5 := FileAccess.get_md5(lp) if FileAccess.file_exists(lp) else ""
		if md5 == "":
			var img := _image(lp)
			if img == null or img.is_empty():
				push_warning("trim pilot: layer not read: " + str(k))
				return []
			read[k] = img
			var h := HashingContext.new()
			h.start(HashingContext.HASH_MD5)
			h.update(img.get_data())
			md5 = "px" + h.finish().hex_encode()
		key += ":" + md5
	if _trims.has(key):
		_trims[jp] = _trims[key]
		return _trims[key]
	var images: Array[Image] = []
	for k in recipe.get("layers", []):
		var img: Image = read[k] if read.has(k) else _image(folder.path_join(str(recipe["files"][k])))
		if img == null or img.is_empty():
			push_warning("trim pilot: layer not read: " + str(k))
			return []
		images.append(compressed(img))
	var arr := Texture2DArray.new()
	if arr.create_from_images(images) != OK:
		push_warning("trim pilot: trim array not made for " + faction)
		return []
	_trims[key] = [arr, recipe]
	_trims[jp] = _trims[key]
	return _trims[key]


static func _plain_look(bm: BaseMaterial3D, faction: String) -> BaseMaterial3D:
	var c := bm.duplicate() as BaseMaterial3D
	var ex: Dictionary = (bm.get_meta("extras", {}) as Dictionary).duplicate()
	ex.erase("trim_pilot")
	c.set_meta("extras", ex)
	if c.has_meta("trim_dir"):
		c.remove_meta("trim_dir")
	var out = load("res://render/look.gd").hull(c, faction, false)
	return out if out is BaseMaterial3D else c


# The BaseMaterial3D behind any hull surface material, for code that reads albedo, maps or tint from a BaseMaterial3D
# (hit fragments, death debris, section cut maps; Neon blocker 1 on PR 3092). A plain surface is itself; a trim pilot
# surface gives its plain look (same tint, ORM and normal maps, look.gd numbers); an fx_hull wound shader gives what it
# was built on, followed down. Null when none is found.
static func paint_of(mat: Material) -> BaseMaterial3D:
	var m := mat
	for i in 4:
		if m == null:
			return null
		if m is BaseMaterial3D:
			return m
		if m.has_meta("trim_plain"):
			m = m.get_meta("trim_plain") as Material
		elif m.has_meta("fx_hull_source"):
			m = m.get_meta("fx_hull_source") as Material
		else:
			return null
	return m as BaseMaterial3D


static func _slot(m: ShaderMaterial, uniform: String, role: Dictionary, last: String) -> void:
	m.set_shader_parameter(uniform, Vector4(float(role.get("layer", -1)), float(role.get("size", 1.0)),
		float(role.get("normal", 0.0)), float(role.get(last, 0.0))))


# The pilot surface as the game draws it. _read (look.gd READ row) is kept for the hook; the light numbers come from _plain_look.
static func material(src: Material, faction: String, _read := {}) -> Material:
	if src is ShaderMaterial and src.has_meta("look_hull"):
		return src
	var bm := src as BaseMaterial3D
	var ex: Dictionary = src.get_meta("extras", {})
	var folder := folder_of(src)
	var trim := trim_set(folder, str(ex.get("trim_faction", faction))) if folder != "" else []
	var aux_name := str(ex.get("trim_aux", ""))
	if bm == null or trim.is_empty() or not aux_name.ends_with(".png"):
		push_warning("trim pilot: %s falls back to its plain maps (folder %s)" % [src.resource_name, folder])
		return src
	var aux_path := folder.trim_suffix("/").trim_suffix("\\") + "/" + aux_name.trim_suffix(".png") + ".png"
	var aux := _tex(aux_path)
	if aux == null:
		return src
	var recipe: Dictionary = trim[1]
	var sh := shader()
	if sh.code == "":
		sh.code = SHADER_CODE
	var m := ShaderMaterial.new()
	m.shader = sh
	m.resource_name = bm.resource_name
	m.set_shader_parameter("tm_tint", bm.albedo_texture)
	m.set_shader_parameter("tm_orm", bm.orm_texture if bm is ORMMaterial3D else bm.roughness_texture)
	m.set_shader_parameter("tm_normal", bm.normal_texture)
	m.set_shader_parameter("tm_aux", aux)
	m.set_shader_parameter("tm_trim", trim[0])
	m.set_shader_parameter("tm_length", float(ex.get("trim_length", 14.5)))
	m.set_shader_parameter("tm_plates", bool(recipe.get("plates", false)))
	var roles: Dictionary = recipe.get("roles", {})
	for name in roles:
		var role: Dictionary = roles[name]
		match str(role.get("slot", "")):
			"d1":
				_slot(m, "tm_d1", role, "tone")
				m.set_shader_parameter("tm_d1_rough", float(role.get("rough", 0.0)))
			"d2":
				_slot(m, "tm_d2", role, "tone")
				m.set_shader_parameter("tm_d2_rough", float(role.get("rough", 0.0)))
			"scuff":
				_slot(m, "tm_scuff", role, "amount")
				m.set_shader_parameter("tm_scuff_rough", float(role.get("rough", 0.0)))
				m.set_shader_parameter("tm_scuff_edges", bool(role.get("edges", false)))
			"rivet":
				_slot(m, "tm_rivet", role, "amount")
			"chip":
				_slot(m, "tm_chip", role, "soft")
	var wear: Dictionary = recipe.get("wear", {})
	m.set_shader_parameter("tm_wear_on", bool(wear.get("on", false)))
	var bare: Array = wear.get("bare", [0.3, 0.3, 0.3])
	m.set_shader_parameter("tm_bare", Vector3(float(bare[0]), float(bare[1]), float(bare[2])))
	m.set_shader_parameter("tm_bare_rough", float(wear["bare_roughness"]) if wear.get("bare_roughness") != null else -1.0)
	# the plain look of this same surface: look.gd's hull() on a copy without the pilot mark (its maps are the pilot's own
	# small ones, so nothing big loads), read back as shader numbers
	var plain := _plain_look(bm, faction)
	var e0 := maxf(bm.emission_energy_multiplier, 1e-4)
	m.set_shader_parameter("tm_emit", float(recipe.get("kmax", 32.0)) * float(recipe.get("emission_strength", 0.0)) * plain.emission_energy_multiplier / e0)
	m.set_shader_parameter("tm_albedo_k", plain.albedo_color)
	m.set_shader_parameter("tm_metal_k", plain.metallic)
	m.set_shader_parameter("tm_rough_k", plain.roughness)
	m.set_shader_parameter("tm_spec", plain.metallic_specular)
	m.set_shader_parameter("tm_coat", plain.clearcoat if plain.clearcoat_enabled else 0.0)
	m.set_shader_parameter("tm_coat_rough", plain.clearcoat_roughness)
	m.set_shader_parameter("tm_ao_light", plain.ao_light_affect)
	m.set_shader_parameter("hull_emission_energy", plain.emission_energy_multiplier)
	m.set_shader_parameter("tm_rim", plain.rim if plain.rim_enabled else 0.0)
	m.set_shader_parameter("tm_rim_tint", plain.rim_tint)
	m.set_meta("extras", ex)
	m.set_meta("trim_dir", folder)
	m.set_meta("trim_plain", plain)   # what paint_of hands to code that needs a BaseMaterial3D (fragments, debris, cuts)
	for k in ["look_hull", "look_rim_soft", "look_rim_none"]:
		if plain.has_meta(k):
			m.set_meta(k, plain.get_meta(k))
	return m
