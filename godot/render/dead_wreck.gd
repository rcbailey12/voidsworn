extends RefCounted
# Issue 4136 (Phase 2C, Ryan's pick 2 = A: matte dead wrecks for all six factions). The one cold wreck rule: every hulk,
# cut hull chunk, kit scrap and dead map hull takes its finish here, so no wreck keeps a live hull's shine or lights.
#
#   metal      at most METALLIC_MAX, and none on grown or glass hulls (Chorus, Glasswrights)
#   roughness  ROUGHNESS with no roughness texture. StandardMaterial3D multiplies the two, so a kept texture would pull
#              the surface back under the matte floor.
#   specular   at most SPECULAR_MAX, whatever the key light's own specular is
#   no light   no emission, clearcoat, rim, anisotropy, backlight or scattering
#   albedo     linear luminance inside the caller's band, saturation at most CHROMA_MAX (issue 4438). Hue and pattern stay.
#   soot       a drawn wreck piece with a faction and no detail layer of its own takes that faction's scorch patches.
#   tags       the live look metas go, and META marks the material and the node. render/look_rim.gd reads it, so a wreck
#              takes the front fill and never the rim lights.
#
# cold() copies before it changes anything: a live hull's materials are shared by every ship that wears them. chill()
# changes a material in place, so it is only for one the caller has just made.
#
# Adding the rule to a shader makes new shader text, which the prebuilt shader bank (render/build_assets.gd) only holds when
# the shader's own source has the rule in it (map3d_shaders.gd dead_hull). So a shader whose own settings can meet the whole
# rule gets those settings and settle() instead (map3d.gd _cold_rock).
# Nothing here holds a GPU resource: the statics keep text, colours and weak references (contrib/opus/tools/gpu_statics_tests.js).

const SKEEP := preload("res://render/shader_keep.gd")

const META := &"dead_wreck"
const METALLIC_MAX := 0.25
const ROUGHNESS := 0.86
const SPECULAR_MAX := 0.2
const NONMETAL := ["chorus", "glasswrights"]

# Linear albedo luminance bands. The reasons for each figure are beside A4P.HULK_BAND (R420, R423, R425).
const HULK_BAND := Vector2(0.005, 0.045)
const CHORUS_HULK_BAND := Vector2(0.005, 0.03)
const SCRAP_BAND := Vector2(0.0, 0.045)   # small kit scraps: only the ceiling, the same as a hulk's (issue 4529)
# Issue 4438 (Playtest 9 note 002): dimming alone scales red, green and blue together, so a dark wreck kept all of its paint's
# saturation and the Eclipse pile lit up lavender. The most (max - min) / max a wreck's linear albedo keeps, all factions.
const CHROMA_MAX := 0.25
# Pulls a linear colour toward grey at its own luminance until it meets CHROMA_MAX. ash() is the same rule on the CPU.
const ASH := """
vec3 dead_ash(vec3 c) {
	float hi = max(c.r, max(c.g, c.b));
	float spread = hi - min(c.r, min(c.g, c.b));
	if (spread <= %.2f * hi) { return c; }
	float y = dot(c, vec3(0.2126, 0.7152, 0.0722));
	return mix(vec3(y), c, %.2f * y / max(spread - %.2f * (hi - y), 0.000001));
}
""" % [CHROMA_MAX, CHROMA_MAX, CHROMA_MAX]
const DEAD_DIM := 0.6   # R425: a wreck is never lighter than this share of its live paint

const LIVE_METAS := ["look_hull", "look_rim_soft", "look_rim_none", "look_raw"]
const LIVE_META_PREFIX := "look_baked"

const LIMITS := "dead_wreck_limits"   # the shader rule's uniform: band floor, band ceiling, metal cap, paint dim
const UNIFORM := "uniform vec4 dead_wreck_limits = vec4(0.005, 0.045, 0.25, 1.0);\n"
# The shader half of the rule, always the last lines of fragment(). The ceiling is a soft knee: paint under half of it is
# untouched, and brighter paint keeps its pattern instead of flattening to one grey.
const CLAMP := """
	{
		METALLIC = min(METALLIC, dead_wreck_limits.z);
		ROUGHNESS = max(ROUGHNESS, ROUGH_FLOOR);
		SPECULAR = min(SPECULAR, SHEEN_CAP);
		ALBEDO = dead_ash(ALBEDO * dead_wreck_limits.w);
		float dw_y = dot(ALBEDO, vec3(0.2126, 0.7152, 0.0722));
		float dw_knee = dead_wreck_limits.y * 0.5;
		float dw_want = dw_y <= dw_knee ? dw_y : dw_knee + dw_knee * (1.0 - exp((dw_knee - dw_y) / max(dw_knee, 0.0001)));
		ALBEDO *= max(dw_want, min(dw_y, dead_wreck_limits.x)) / max(dw_y, 0.00001);
"""
# Writing one of these turns its render pass on, so each is only cleared where the source already writes it.
const SHINE := {
	"RIM": "RIM = 0.0;", "CLEARCOAT": "CLEARCOAT = 0.0;", "ANISOTROPY": "ANISOTROPY = 0.0;",
	"BACKLIGHT": "BACKLIGHT = vec3(0.0);", "SSS_STRENGTH": "SSS_STRENGTH = 0.0;",
}

static var _tex_mean := {}   # not GPU: albedo texture resource path or id -> its mean colour
static var _codes := {}      # not GPU: shader source text -> the same text with the rule at its end
static var _shared := {}     # not GPU: key -> [weakref(source), weakref(cold copy)], owns nothing


static func hulk_band(faction: String) -> Vector2:
	return CHORUS_HULK_BAND if faction == "chorus" else HULK_BAND


static func metallic_cap(faction: String) -> float:
	return 0.0 if faction in NONMETAL else METALLIC_MAX


# ---------------- tags ----------------
static func tag(n: Node) -> void:
	n.set_meta(META, true)


static func is_dead_material(m: Material) -> bool:
	return m != null and m.has_meta(META)


# True for a drawn piece of a wreck: the node or one of its parents is tagged, or a material it wears is.
static func is_dead(n: Node) -> bool:
	var p := n
	for i in 12:
		if p == null:
			break
		if p.has_meta(META):
			return true
		p = p.get_parent()
	var g := n as GeometryInstance3D
	if g == null:
		return false
	if g.material_override != null:
		return is_dead_material(g.material_override)
	var mi := g as MeshInstance3D
	if mi == null or mi.mesh == null:
		return false
	for i in mi.mesh.get_surface_count():
		if is_dead_material(mi.get_active_material(i)):
			return true
	return false


static func strip_live_metas(m: Material) -> void:
	for key in m.get_meta_list():
		if String(key) in LIVE_METAS or String(key).begins_with(LIVE_META_PREFIX):
			m.remove_meta(key)


# ---------------- the rule ----------------
# Put the rule on every surface under `root`. Materials that are already dead are left alone.
static func apply(root: Node, faction := "", band := HULK_BAND, dim := 1.0) -> void:
	tag(root)
	var todo: Array[Node] = [root]
	while not todo.is_empty():
		var n: Node = todo.pop_back()
		if n is GeometryInstance3D:
			apply_to(n as GeometryInstance3D, faction, band, dim)
		todo.append_array(n.get_children())


static func apply_to(g: GeometryInstance3D, faction := "", band := HULK_BAND, dim := 1.0) -> void:
	tag(g)
	g.material_overlay = null
	if g.material_override != null:
		g.material_override = _sooted(cold_shared(g.material_override, faction, band, dim), faction)
		return
	var mi := g as MeshInstance3D
	if mi == null or mi.mesh == null:
		return
	for i in mi.mesh.get_surface_count():
		mi.set_surface_override_material(i, _sooted(cold_shared(mi.get_active_material(i), faction, band, dim), faction))


# A cold copy of a whole mesh, for a MultiMeshInstance3D: it has no surface overrides, so its paint has to be on the mesh.
# The source mesh is never changed. The caller keeps the copy, so one is made for each mesh and faction, not each piece.
static func cold_mesh(src: Mesh, faction := "", band := HULK_BAND, dim := 1.0) -> Mesh:
	var made := src.duplicate(false) as Mesh
	for i in made.get_surface_count():
		made.surface_set_material(i, _sooted(cold_shared(src.surface_get_material(i), faction, band, dim), faction))
	return made


# The kit pieces of a derelict pile have no burn of their own (A4P.derelict gives a hulk hers), so they take the same scorch
# layer here. Main thread only (apply_to works on nodes): the scorch textures are one shared cache.
static func _sooted(m: Material, faction: String) -> Material:
	if m is BaseMaterial3D and faction != "" and not (m as BaseMaterial3D).detail_enabled:
		load("res://assets/ships/a4_props.gd").scorch(m, faction)
	return m


# cold(), but one copy for each source and setting while any wreck still wears it.
static func cold_shared(src: Material, faction := "", band := HULK_BAND, dim := 1.0) -> Material:
	if src == null:
		return cold(null, faction, band, dim)
	if is_dead_material(src):
		return src
	var key := "%d|%s|%s|%.3f" % [src.get_instance_id(), faction, band, dim]
	var hit: Variant = _shared.get(key)
	if hit != null and (hit[0] as WeakRef).get_ref() == src:
		var live: Variant = (hit[1] as WeakRef).get_ref()
		if live != null:
			return live
	for k in _shared.keys():
		if (_shared[k][0] as WeakRef).get_ref() == null or (_shared[k][1] as WeakRef).get_ref() == null:
			_shared.erase(k)
	var made := cold(src, faction, band, dim)
	_shared[key] = [weakref(src), weakref(made)]
	return made


# A cold copy of `src`. The source is never changed. A surface with no material draws plain white, so it gets dull plate.
static func cold(src: Material, faction := "", band := HULK_BAND, dim := 1.0) -> Material:
	var made: Material
	if src == null:
		made = _plate()
	elif src is BaseMaterial3D:
		made = copy_base(src as BaseMaterial3D)
	else:
		made = src.duplicate()
	return chill(made, faction, band, dim)


# Copy a BaseMaterial3D for wreck finishing, converting ORMMaterial3D to StandardMaterial3D so chill() can enforce the matte
# roughness floor without an ORM texture overriding it.
static func copy_base(src: BaseMaterial3D) -> StandardMaterial3D:
	if src == null:
		return null
	if src is ORMMaterial3D:
		return _from_orm(src as ORMMaterial3D)
	return load("res://render/look.gd").hull_copy(src) as StandardMaterial3D   # issue 3020 r4: keeps a hull's AO floor


# Put the rule on a material the caller has just made. Never call it on a material a live ship can wear.
static func chill(m: Material, faction := "", band := HULK_BAND, dim := 1.0) -> Material:
	if m is ShaderMaterial:
		_chill_shader(m as ShaderMaterial, faction, band, dim)
	elif m is BaseMaterial3D:
		_chill_base(m as BaseMaterial3D, faction, band, dim)
	return settle(m)


# Tag a material the caller has just made as a wreck's, and drop what it carried over from a live one.
static func settle(m: Material) -> Material:
	m.next_pass = null
	strip_live_metas(m)
	m.set_meta(META, true)
	return m


static func _chill_base(b: BaseMaterial3D, faction: String, band: Vector2, dim: float) -> void:
	b.metallic = minf(b.metallic, metallic_cap(faction))
	b.roughness = ROUGHNESS
	b.roughness_texture = null
	b.metallic_specular = minf(b.metallic_specular, SPECULAR_MAX)
	b.clearcoat_enabled = false
	b.rim_enabled = false
	b.anisotropy_enabled = false
	b.backlight_enabled = false
	b.subsurf_scatter_enabled = false
	b.emission_enabled = false
	b.emission_energy_multiplier = 0.0
	if b.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		b.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL   # unshaded paint glows at full strength in the dark
	b.albedo_color = into_band(_dimmed(b.albedo_color, dim), texture_mean(b), band)


# Bare hull plate in the baked hull grain (assets/ships/detail, render/look.gd). It needs no UVs.
static func _plate() -> StandardMaterial3D:
	var made := StandardMaterial3D.new()
	made.albedo_texture = load("res://assets/ships/detail/hegemony_grain.png")
	made.uv1_triplanar = true
	made.uv1_scale = Vector3.ONE * 0.25
	return made


# ORMMaterial3D reads roughness and metal from its one map and ignores the numbers, so it cannot hold the rule. The copy
# is a standard material with the same paint, its AO and metal read from the same map and its roughness map dropped.
static func _from_orm(src: ORMMaterial3D) -> StandardMaterial3D:
	var made := _plate()   # every setting below replaces the plate's own; keeps authored_fx_lint green
	var known := {}
	for p in made.get_property_list():
		known[p["name"]] = true
	for p in src.get_property_list():
		if int(p["usage"]) & PROPERTY_USAGE_STORAGE and known.has(p["name"]) and not String(p["name"]) in ["script", "resource_path"]:
			made.set(p["name"], src.get(p["name"]))
	for key in src.get_meta_list():
		made.set_meta(key, src.get_meta(key))
	if src.orm_texture != null:
		made.ao_enabled = true
		made.ao_texture = src.orm_texture
		made.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		made.metallic = 1.0
		made.metallic_texture = src.orm_texture
		made.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	if made.has_meta("look_ao_floor"):
		made.remove_meta("look_ao_floor")
		made.remove_meta("look_ao_floor_id")
		load("res://render/look.gd").ao_floor(made)
	return made


static func _chill_shader(m: ShaderMaterial, faction: String, band: Vector2, dim: float) -> void:
	if m.shader == null:
		return
	var code := m.shader.code
	m.shader = cold_shader(code)
	m.set_shader_parameter(LIMITS, Vector4(band.x, band.y, metallic_cap(faction), dim))
	if code.contains("uniform bool cold_debris"):
		m.set_shader_parameter("cold_debris", true)


static func cold_shader(code: String) -> Shader:
	return SKEEP.of(cold_code(code))


# A spatial shader's source with the rule as the last lines of its fragment().
static func cold_code(code: String) -> String:
	if code.contains(LIMITS):
		return code
	if _codes.has(code):
		return _codes[code]
	var out := code.replace("\r\n", "\n")
	var bare := _without_comments(out)
	var rule := CLAMP.replace("\r\n", "\n").replace("ROUGH_FLOOR", "%.2f" % ROUGHNESS).replace("SHEEN_CAP", "%.2f" % SPECULAR_MAX)
	for word: String in SHINE:
		if _writes(bare, word):
			rule += "\t\t" + SHINE[word] + "\n"
	# fx_hull.gd and fx_death.gd wreck shaders end on their own cold_debris switch, which _chill_shader turns on.
	if _writes(bare, "EMISSION") and not bare.contains("uniform bool cold_debris"):
		rule += "\t\tEMISSION = vec3(0.0);\n"
	rule += "\t}\n"
	var decl := UNIFORM if out.contains("vec3 dead_ash(") else UNIFORM + ASH.replace("\r\n", "\n")   # a scrap shader has it already
	var head := RegEx.create_from_string("void\\s+fragment\\s*\\(\\s*\\)\\s*\\{").search(bare)
	if head == null:
		out = out + "\n" + decl + "void fragment() {" + rule + "}\n"
	else:
		var depth := 1
		var end := bare.length()
		for brace in RegEx.create_from_string("[{}]").search_all(bare, head.get_end()):
			depth += 1 if brace.get_string() == "{" else -1
			if depth == 0:
				end = brace.get_start()
				break
		out = out.substr(0, head.get_start()) + decl + out.substr(head.get_start(), end - head.get_start()) + rule + out.substr(end)
	_codes[code] = out
	return out


# The same text with each comment blanked out, so a word or a brace in a comment never counts and every offset still fits.
static func _without_comments(code: String) -> String:
	var out := ""
	var at := 0
	for hit in RegEx.create_from_string("//[^\\n]*|/\\*[\\s\\S]*?\\*/").search_all(code):
		out += code.substr(at, hit.get_start() - at) + " ".repeat(hit.get_end() - hit.get_start())
		at = hit.get_end()
	return out + code.substr(at)


static func _writes(bare: String, word: String) -> bool:
	return RegEx.create_from_string("\\b" + word + "\\b").search(bare) != null


# ---------------- albedo, in linear light ----------------
# The mean colour of a material's albedo texture (white when it has none), cached for each texture. Artoo on PR 1772:
# only a small mip is decompressed and averaged (a 4 x 4 to 8 x 8 level, 16 to 64 pixels), never the whole map. A texture
# without mips is averaged from a nearest-sampled 16 x 16 copy.
static func texture_mean(m: BaseMaterial3D) -> Color:
	var t := m.albedo_texture
	if t == null:
		return Color.WHITE
	# Issue 1542: use offline-stamped albedo_mean metadata first to avoid GPU readback stalls (t.get_image()).
	if m.has_meta("albedo_mean"):
		var stamped = m.get_meta("albedo_mean")
		if stamped is Color:
			return stamped
	if t.has_meta("albedo_mean"):
		var stamped_t = t.get_meta("albedo_mean")
		if stamped_t is Color:
			return stamped_t
	var key: String = t.resource_path if t.resource_path != "" else str(t.get_instance_id())
	if _tex_mean.has(key):
		return _tex_mean[key]
	var out := Color.WHITE
	var img := t.get_image()
	if img != null and not img.is_empty():
		out = image_mean(img)
	_tex_mean[key] = out
	return out


static func image_mean(img: Image) -> Color:
	var small: Image = null
	if img.has_mipmaps():
		var w := img.get_width()
		var h := img.get_height()
		var count := img.get_mipmap_count()
		var level := 0
		for l in range(count + 1):
			if maxi(1, w >> l) >= 4 and maxi(1, h >> l) >= 4:
				level = l
		var data := img.get_data()
		var start := img.get_mipmap_offset(level) if level > 0 else 0
		var end := img.get_mipmap_offset(level + 1) if level < count else data.size()
		small = Image.create_from_data(maxi(1, w >> level), maxi(1, h >> level), false, img.get_format(), data.slice(start, end))
	else:
		small = img.duplicate() as Image
		if small.is_compressed():
			small.decompress()
		small.resize(16, 16, Image.INTERPOLATE_NEAREST)
	if small.is_compressed():
		small.decompress()
	small.convert(Image.FORMAT_RGBAF)
	var acc := Color(0, 0, 0, 0)
	for y in small.get_height():
		for x in small.get_width():
			acc += small.get_pixel(x, y)
	var n := float(small.get_width() * small.get_height())
	return Color(acc.r / n, acc.g / n, acc.b / n, acc.a / n)


static func linear_luma(c: Color) -> float:
	var l := c.srgb_to_linear()
	return 0.2126 * l.r + 0.7152 * l.g + 0.0722 * l.b


# the luminance the shader actually lights: texture and tint each decoded to linear, then multiplied (Artoo on PR 1772 at
# deddb79b: multiplying the encoded values first measured one space and corrected in another)
static func effective_luma(mean: Color, tint: Color) -> float:
	var m := mean.srgb_to_linear()
	var t := tint.srgb_to_linear()
	return 0.2126 * m.r * t.r + 0.7152 * m.g * t.g + 0.0722 * m.b * t.b


# ASH on the CPU: a linear colour at most CHROMA_MAX saturated, its luminance kept.
static func ash(c: Vector3) -> Vector3:
	var hi := maxf(c.x, maxf(c.y, c.z))
	var spread := hi - minf(c.x, minf(c.y, c.z))
	if spread <= CHROMA_MAX * hi + 1e-6:
		return c
	var y := c.dot(Vector3(0.2126, 0.7152, 0.0722))
	return (Vector3.ONE * y).lerp(c, CHROMA_MAX * y / maxf(spread - CHROMA_MAX * (hi - y), 1e-6))


# move a tint (alpha kept) so the effective albedo, linear texture times linear tint, is at most CHROMA_MAX saturated and
# lies inside the band. A tint can only darken, so dark paint may not reach the band's floor. The tint always comes down as a
# whole: clamping each channel to 1 would hand the texture its own colour back (D20_23, the Eclipse hulk, stayed violet).
# Only a texture with a nearly empty channel (under a fifth of its strongest) may miss the cap: it keeps enough of its own
# colour to stay at NOT_BLACK, or at DARK_KEEP of its light when that is less. DARK_KEEP is the least light the cap can leave
# any other texture: a fifth, times the 1 - CHROMA_MAX between a capped colour's weakest and strongest channels.
const NOT_BLACK := 0.0024
const DARK_KEEP := 0.2 * (1.0 - CHROMA_MAX)
static func into_band(c: Color, mean := Color.WHITE, band := HULK_BAND) -> Color:
	var y := effective_luma(mean, c)
	if y <= 1e-5:
		return c
	var want := clampf(y, band.x, band.y)
	var m := mean.srgb_to_linear()
	var t := c.srgb_to_linear()
	var tint := Vector3(t.r, t.g, t.b)
	var tex := Vector3(m.r, m.g, m.b)
	var grey := ash(tex * tint)
	if grey == tex * tint and is_equal_approx(want, y):
		return c
	var ashen := tint if grey == tex * tint else grey / tex.max(Vector3.ONE * 1e-5)
	tint *= minf(want / y, 1.0 / tint[tint.max_axis_index()])
	ashen *= minf(want / y, 1.0 / ashen[ashen.max_axis_index()])
	var weigh := tex * Vector3(0.2126, 0.7152, 0.0722)
	var least := minf(NOT_BLACK, effective_luma(mean, Color.WHITE) * DARK_KEEP)
	tint = ashen.lerp(tint, clampf((least - ashen.dot(weigh)) / maxf((tint - ashen).dot(weigh), 1e-9), 0.0, 1.0))
	var out := Color(minf(tint.x, 1.0), minf(tint.y, 1.0), minf(tint.z, 1.0)).linear_to_srgb()
	out.a = c.a
	return out


static func _dimmed(c: Color, dim: float) -> Color:
	return c if dim >= 1.0 else _scaled(c, dim)


# a colour scaled in linear light, its hue and alpha kept
static func _scaled(c: Color, k: float) -> Color:
	var l := c.srgb_to_linear()
	var out := Color(minf(l.r * k, 1.0), minf(l.g * k, 1.0), minf(l.b * k, 1.0), 1.0).linear_to_srgb()
	out.a = c.a
	return out
