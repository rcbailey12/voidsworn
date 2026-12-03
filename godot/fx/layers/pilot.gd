extends RefCounted
# Refs #2533. The reviewed layer packs are shared by the staged death and impact paths.

const SWITCH := preload("res://fx/fx_layers.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const WEIGHT := preload("res://fx/weapon_weight.gd")
const DIR := "res://fx/atlases/layer_pilots/"
const SUNWARD := "sunward_death"
const GLASS := "glasswright_death"
const HIT := "sunward_heavy_hit"
const CHANNELS := {"atlas": "color", "motion": "flow", "thickness": "thickness"}
const SEAM_GLASS := Vector3(0.08, 0.12, 0.15)
const CHARRED_EDGE := Vector3(0.030, 0.024, 0.020)
const EMBER := Vector3(0.85, 0.18, 0.035)
const EMBER_SECONDS := 3.0
const GLINT_SECONDS := 0.40
const SCRAP_LENGTH := 0.24   # same hull-relative throw scale for both pilot deaths
const GLASS_RIBS := [
	"lw_debris_glasswright_death/glass_lattice_rib_01.glb",
	"lw_debris_glasswright_death/glass_lattice_rib_02.glb",
	"lw_debris_glasswright_death/glass_lattice_rib_03.glb",
]

const SEAM_TELL := """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
""" + SH.COMMON + """
uniform vec2 opening;
uniform vec3 grow;
uniform vec3 centre;
uniform float half_span;
uniform float lift;
uniform vec3 pigment;
varying float across;
varying float along;

void vertex() {
	vec3 pv = (VIEW_MATRIX * MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 tangent = (VIEW_MATRIX * MODEL_MATRIX * vec4(NORMAL, 0.0)).xy;
	vec2 dir = tangent / max(length(tangent), 0.00001);
	float pixel = px_world(1.0, max(-pv.z, 0.01), PROJECTION_MATRIX);
	pv.xy += pixel * (vec2(-dir.y, dir.x) * UV.y * 1.65 + dir * UV.x * 0.55);
	pv.z += min(pixel * 0.35, lift);
	POSITION = PROJECTION_MATRIX * vec4(pv, 1.0);
	across = UV.y;
	along = clamp(0.5 + dot(VERTEX - centre, grow) / (2.0 * half_span), 0.0, 1.0);
}

void fragment() {
	float opened = smoothstep(opening.x, opening.y, scene_t) * 1.18;
	float passed = opened - along;
	float mask = smoothstep(0.0, 0.09, passed) * (1.0 - smoothstep(0.22, 1.0, abs(across)));
	float tip = 1.0 - smoothstep(0.03, 0.24, passed);
	ALBEDO = mix(pigment, vec3(1.0, 0.46, 0.16), tip * 0.6) * fx_gain;
	ALPHA = mask * mix(0.65 + tip * 0.26, 0.55, fx_calm);
}
"""


# Trace the exact shared boundaries emitted by the cutter. The ribbon's width is set in the shader,
# so the same points stay readable at battle distance and do not become broad rings in a close-up.
static func seam_mesh(edges: PackedVector3Array) -> ArrayMesh:
	if edges.is_empty():
		return null
	var verts := PackedVector3Array()
	var tangents := PackedVector3Array()
	var uv := PackedVector2Array()
	var indices := PackedInt32Array()
	for i in range(0, edges.size(), 2):
		var a := edges[i]
		var b := edges[i + 1]
		if a.is_equal_approx(b):
			continue
		var tangent := (b - a).normalized()
		var at := verts.size()
		verts.append_array(PackedVector3Array([a, a, b, b]))
		tangents.append_array(PackedVector3Array([tangent, tangent, tangent, tangent]))
		uv.append_array(PackedVector2Array([Vector2(-1, -1), Vector2(-1, 1), Vector2(1, -1), Vector2(1, 1)]))
		indices.append_array(PackedInt32Array([at, at + 1, at + 2, at + 2, at + 1, at + 3]))
	if verts.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = tangents
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

const PIECE_FINISH := """
shader_type spatial;
render_mode cull_disabled, fog_disabled;
global uniform float scene_t;
global uniform float fx_gain;
uniform float born;
uniform vec3 pigment;
uniform vec3 ember_color;
uniform float cool_seconds;
uniform float metalness;
uniform float rough;
uniform bool glass;
uniform bool cut_edge;
varying vec3 local_point;

void vertex() { local_point = VERTEX; }

void fragment() {
	float age = max(scene_t - born, 0.0);
	float p = dot(local_point, vec3(21.0, 13.0, 17.0));
	float grain = 0.5 + 0.3 * sin(p) + 0.2 * sin(p * 2.3 + local_point.z * 31.0);
	ALBEDO = pigment * mix(0.83, 1.07, grain);
	METALLIC = metalness;
	ROUGHNESS = rough;
	SPECULAR = 0.35;
	if (cut_edge) {
		float life = clamp(1.0 - age / max(cool_seconds, 0.001), 0.0, 1.0);
		float grazing = 1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
		if (glass) {
			vec3 prism = mix(vec3(0.28, 0.68, 0.80), vec3(0.71, 0.44, 0.75), grain);
			ALBEDO *= mix(vec3(0.80, 1.10, 1.10), vec3(1.30, 0.85, 1.20), grain);
			EMISSION = prism * smoothstep(0.73, 0.98, grazing) * life * life * 0.36 * fx_gain;
		} else {
			// Fine, broken heat runs on the authored wall. Most of the cut face stays dark, even at birth.
			float fold = abs(sin(p * 1.7 + 0.55 * sin(local_point.y * 42.0)));
			float line = (1.0 - smoothstep(0.06, 0.23, fold)) * smoothstep(0.24, 0.61, grain);
			EMISSION = ember_color * line * life * life * 0.36 * fx_gain;
		}
	}
}
"""

static var _events: Dictionary = {}  # not GPU: parsed registry.json (strings and numbers only)
static var _registry_read := false


static func event(key: String) -> Dictionary:
	if not _registry_read:
		_registry_read = true
		var file := FileAccess.open(DIR + "registry.json", FileAccess.READ)
		var doc: Variant = JSON.parse_string(file.get_as_text()) if file != null else null
		if doc is Dictionary and doc.get("events") is Dictionary:
			_events = doc["events"]
	var row: Variant = _events.get(key)
	return row if row is Dictionary else {}


static func death_key(src) -> String:
	if src == null or src.squadron:
		return ""
	for key in [SUNWARD, GLASS]:
		var e := event(key)
		if src.faction == e.get("faction") and src.hull.code == e.get("hull"):
			return key
	return ""


static func heavy_hit(lk: String, faction: String, hd: Dictionary) -> bool:
	return lk == "macro" and faction == "voidsworn" and float(hd.get("hull", 0.0)) > 0.0 \
		and WEIGHT.severity(hd, false, bool(hd.get("fatal", false))) == WEIGHT.Severity.HEAVY


static func _path(kind: String, channel: String) -> String:
	return DIR + "%s/%s_%s.png" % [kind, kind, channel]


static func bindings(key: String, layer: String) -> Dictionary:
	var e := event(key)
	var maps: Variant = e.get("maps")
	var uv: Variant = e.get("origin_uv")
	if not maps is Dictionary or not uv is Array or uv.size() != 2 or not _number(uv[0]) or not _number(uv[1]):
		return {}
	var row: Variant = maps.get(layer)
	if not row is Dictionary or not row.get("kind") is String or not _number(row.get("pixels")):
		return {}
	var out := {}
	for uniform in CHANNELS:
		var path := _path(row["kind"], CHANNELS[uniform])
		if not ResourceLoader.exists(path, "Texture2D"):
			return {}
		var tex := load(path) as Texture2D
		if tex == null or tex.get_size() != Vector2.ONE * float(row["pixels"]):
			return {}
		out[uniform] = tex
	return out


static func _number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))


# The pilot camera baked +U along the jet. Rotate the card in projected space and put the measured bake origin on
# the true contact, without mirroring the flow vectors. Scorch instead rides a plane tangent to the contacted metal.
static func _shader() -> String:
	return SH.DEATH_FLIPBOOK.replace("varying float elapsed;", """
uniform vec2 pilot_origin = vec2(0.5);
uniform bool pilot_surface = false;
uniform bool pilot_attached = false;
uniform bool pilot_death_scorch = false;
uniform bool metal_hit_vapour = false;
uniform bool metal_death_vapour = false;
uniform vec4 metal_mote_tint : source_color = vec4(0.0);
varying float elapsed;
""").replace("vec2 axis = (VIEW_MATRIX * vec4(tear_normal, 0.0)).xy;",
		"vec2 axis = (VIEW_MATRIX * vec4(pilot_attached ? mat3(MODEL_MATRIX) * tear_normal : tear_normal, 0.0)).xy;") \
		.replace("vec2 offset = (right * local.x * mix(1.0, 0.6, directional) + up * local.y) * size;",
		"""local += vec2(0.5 - pilot_origin.x, pilot_origin.y - 0.5);
	vec2 along = mix(vec2(1.0, 0.0), axis, directional);
	vec2 offset = (along * local.x + vec2(-along.y, along.x) * local.y) * size;""") \
		.replace("POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(offset, 0.0), 1.0);",
			"""if (pilot_surface) {
		POSITION = PROJECTION_MATRIX * VIEW_MATRIX * (MODEL_MATRIX * vec4(local * size, 0.0, 1.0));
	} else {
		POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(offset, 0.0), 1.0);
	}""").replace("atlas_rect.xy + vec2(UV.x, mix(UV.y, 1.0 - UV.y, directional)) * atlas_rect.zw", "UV") \
		.replace("gas.a * fade * soft *", "gas.a * fade * (pilot_surface ? 1.0 : soft) *") \
		.replace("keep = clamp(thick.b, 0.0, 1.0);", """keep = clamp(thick.b, 0.0, 1.0);
	if (pilot_death_scorch) { ALBEDO *= mix(vec3(0.22), vec3(0.56, 0.32, 0.18), keep); }
	if (metal_death_vapour) {
		ALBEDO = vec3(dot(ALBEDO, vec3(0.2126, 0.7152, 0.0722))) * 0.45;
	} else if (metal_hit_vapour) {
		float lum = dot(ALBEDO, vec3(0.2126, 0.7152, 0.0722));
		float heat = 1.0 - smoothstep(0.04, 0.22, elapsed);
		ALBEDO = lum * mix(vec3(0.53), mix(vec3(1.8, 0.81, 0.35), vec3(1.15), fx_calm), heat * keep);
	} else if (metal_mote_tint.a > 0.0) {
		float lum = dot(ALBEDO, vec3(0.2126, 0.7152, 0.0722));
		ALBEDO = lum * metal_mote_tint.rgb / max(dot(metal_mote_tint.rgb, vec3(0.2126, 0.7152, 0.0722)), 0.08);
	}""")


static func card_material(fx, maps: Dictionary) -> ShaderMaterial:
	var m: ShaderMaterial = fx.mat(_shader(), 1, "#define ROUTE_BAKED\n", "layer pilot")
	for uniform in maps:
		m.set_shader_parameter(uniform, maps[uniform])
	return m


static func tell_material(fx) -> ShaderMaterial:
	return fx.mat(SEAM_TELL, 1, "", "Sunward cut tell")


static func draw(fx, key: String, layer: String, p: Vector3, normal: Vector3, at: float, width: float, life: float,
		power: float, pixels := 0.0, calm := false, src = null, parent: Node3D = null,
		velocity := Vector3.ZERO, frame = null, default_pilot_layer := false, death_blast := false) -> MeshInstance3D:
	if (not default_pilot_layer and not SWITCH.on(layer)) or not p.is_finite() or life <= 0.0:
		return null
	if key == GLASS and layer == "sparks": return null
	var surface := layer == "scorch"
	if surface and (not is_instance_valid(parent) or not parent.is_inside_tree()):
		return null
	var attached := is_instance_valid(parent) and parent.is_inside_tree()
	var maps := bindings(key, layer)
	if maps.is_empty():
		return null
	var e := event(key)
	var kind: String = e["maps"][layer]["kind"]
	var make := card_material.bind(fx, maps)
	var pic: MeshInstance3D
	var axis := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	if attached:
		pic = MeshInstance3D.new()
		pic.name = kind
		pic.mesh = fx.pictures().quad
		pic.material_override = make.call()
		pic.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(pic)
		fx.later(at + life, fx.free_effect.bind(weakref(pic)))
	else:
		pic = fx.picture(kind, make, kind)
		fx.later(at + life, fx.free_picture.bind(weakref(pic), int(pic.get_meta("pic_gen"))))
	# The hit pack's Blender motes are individual compact meshes on curved paths, with no tail or motion streak.
	# Hits of all metal factions reuse those motes and the Mantaflow vapour, even on the fallback hit path.
	var metal_hit_ejecta := key == HIT and not death_blast and layer in ["sparks", "smoke"]
	if metal_hit_ejecta:
		pic.remove_meta("pilot_kind")
		pic.set_meta("metal_hit_ejecta", "droplets" if layer == "sparks" else "vapour")
	else:
		pic.remove_meta("metal_hit_ejecta")
		pic.set_meta("pilot_kind", kind)
	pic.set_meta("fx_picture_kind", layer)
	pic.set_meta("gas_root", p)
	if frame is Transform3D:
		pic.set_meta("spawn_frame", frame)
	pic.extra_cull_margin = width + velocity.length() * life
	pic.global_position = p
	if surface:
		var x := axis.cross(Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT).normalized()
		pic.global_transform = Transform3D(Basis(x, axis.cross(x), axis), p + axis * 0.02)
	var m := pic.material_override as ShaderMaterial
	var uv: Array = e["origin_uv"]
	var tear_jet := key == SUNWARD and layer in ["core", "smoke"]
	m.set_shader_parameter("pilot_origin", Vector2(uv[0], uv[1]))
	m.set_shader_parameter("pic_shape", Vector2(1.0, 0.48 if layer == "core" else 0.36) if tear_jet else Vector2.ONE)
	m.set_shader_parameter("pilot_surface", surface)
	m.set_shader_parameter("pilot_attached", attached and not surface)
	m.set_shader_parameter("pilot_death_scorch", surface and key == SUNWARD)
	m.set_shader_parameter("metal_hit_vapour", metal_hit_ejecta and layer == "smoke")
	m.set_shader_parameter("metal_death_vapour", death_blast and layer == "smoke")
	m.set_shader_parameter("metal_mote_tint", Color.TRANSPARENT)
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("lifetime", life)
	m.set_shader_parameter("extent", width)
	m.set_shader_parameter("min_pixels", pixels)
	m.set_shader_parameter("tear_normal", pic.global_basis.inverse() * axis if attached and not surface else axis)
	m.set_shader_parameter("directional", 1.0 if tear_jet or layer in ["smoke", "sparks"] else 0.0)
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("intensity", minf(power, 1.0) if calm else power)
	if layer in ["flash", "core"]:
		m.set_shader_parameter("soft_flash", 1.0 if calm else 0.0)
		m.set_shader_parameter("calm_intensity", 1.0)
		m.set_shader_parameter("fade_soft_opacity", true)
	fx.record_spawn(src, p, surface, frame)
	if src != null and frame is Transform3D and (key != HIT or death_blast) and not surface:
		var kind_name := {"flash": "death flash", "core": "death fireball", "smoke": "death puff"}
		if kind_name.has(layer): fx.record_surface_origin(src, kind_name[layer], pic.global_position, frame)
	return pic


## The weapon fireball, then only its dark vapour. Use the caller's blast size and flash permit.
static func death_fireball(fx, s, p: Vector3, n: Vector3, width: float, pixels: float, soft: bool,
		frame, anchor: Node3D = null, push := Vector3.ZERO) -> bool:
	var body := draw(fx, HIT, "core", p, n, fx.now, width, 0.30,
		1.4, pixels, soft, s, anchor, Vector3.ZERO, frame, true, true)
	if body == null: return false
	if fx.quality == "low": return true
	var attached := is_instance_valid(anchor) and anchor.is_inside_tree()
	var local := anchor.to_local(p) if attached else p
	var local_dir := anchor.global_basis.inverse() * n if attached else n
	fx.later(fx.now + 0.12, func l_death_vapour() -> void:
		if attached and (not is_instance_valid(anchor) or not anchor.is_inside_tree() or anchor.is_queued_for_deletion()): return
		var site := anchor.to_global(local) if attached else local
		var axis := (anchor.global_basis * local_dir).normalized() if attached else n
		var pose = anchor.global_transform * Transform3D(Basis.IDENTITY,
			-Vector3(anchor.get_meta("piece_cen", Vector3.ZERO))) if attached else frame
		draw(fx, HIT, "smoke", site, axis, fx.now, width * 0.76, 0.43, 0.72,
			0.0, false, s, anchor if attached else null, push, pose, true, true))
	return true


static func flash(fx, key: String, stock: MeshInstance3D, p: Vector3, normal: Vector3, src = null) -> bool:
	var m := stock.material_override as ShaderMaterial
	if m == null:
		return false
	var divisor: float = maxf(float(m.get_shader_parameter("size_divisor")), 1.0)
	var width: float = float(m.get_shader_parameter("extent")) / divisor
	var floor_px: float = float(m.get_shader_parameter("min_pixels")) / divisor
	var frame = stock.get_meta("spawn_frame") if stock.has_meta("spawn_frame") else null
	var pic := draw(fx, key, "flash", p, normal, float(m.get_shader_parameter("born")), width,
		float(m.get_shader_parameter("lifetime")), float(m.get_shader_parameter("intensity")), floor_px,
		float(m.get_shader_parameter("soft_flash")) > 0.0, src, null, Vector3.ZERO, frame, true)
	if pic == null:
		return false
	stock.hide()
	return true


# GLB vertices are already converted to Y-up by Blender. Motion records are in the original Z-up card coordinates.
static func _card(values: Array) -> Vector3:
	return Vector3(values[0], values[2], -values[1])


static func _piece_finish(fx, glass: bool, edge: bool) -> ShaderMaterial:
	var m: ShaderMaterial = fx.mat(PIECE_FINISH, 0, "", "pilot death finish")
	m.set_shader_parameter("born", fx.now)
	m.set_shader_parameter("pigment", SEAM_GLASS * 0.32 if glass else CHARRED_EDGE)
	m.set_shader_parameter("ember_color", EMBER)
	m.set_shader_parameter("cool_seconds", GLINT_SECONDS if glass else EMBER_SECONDS)
	m.set_shader_parameter("metalness", (0.12 if edge else 0.58) if glass else 0.25)
	m.set_shader_parameter("rough", (0.28 if edge else 0.24) if glass else 0.84)
	m.set_shader_parameter("glass", glass)
	m.set_shader_parameter("cut_edge", edge)
	return m


static func _piece_mesh(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D: return node
	var meshes := node.find_children("*", "MeshInstance3D", true, false)
	return meshes[0] as MeshInstance3D if not meshes.is_empty() else null


static func _cold_shell(source: Material) -> Material:
	var mat := source.duplicate() as Material
	if mat is ShaderMaterial:
		# Keep the live shader, textures and paint settings. Detached skin has no running lights,
		# active holes or crawling fracture web. The torn material supplies its own brief edge catch.
		for key in ["fx_power", "fx_mouth_count", "fx_scorch_count"]:
			mat.set_shader_parameter(key, 0)
		# The powered-down glass reads its dye from the emission map before the
		# death shader shuts off the light. Preserve that map and its paint mask.
		mat.set_shader_parameter("death_hold", 1.0)
		mat.set_shader_parameter("fx_strain_k", Vector3.ZERO)
		mat.set_shader_parameter("glass_web_span", Vector2.ZERO)
	elif mat is BaseMaterial3D:
		mat.emission_enabled = false
	return mat


static func _painted_mesh(baked: Mesh, patch: Dictionary) -> ArrayMesh:
	if baked == null or baked.get_surface_count() != 2: return null
	var arrays := baked.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var outside := PackedInt32Array()
	var inside := PackedInt32Array()
	for i in range(0, indices.size(), 3):
		var a := points[indices[i]]
		var n := (points[indices[i + 2]] - a).cross(points[indices[i + 1]] - a)
		if n.y >= 0.0:
			outside.append(indices[i])
			outside.append(indices[i + 1])
			outside.append(indices[i + 2])
		else:
			inside.append(indices[i])
			inside.append(indices[i + 1])
			inside.append(indices[i + 2])
	if outside.is_empty(): return null
	# The old GLB has no hull UVs. Rechart the outer skin inside the actual source
	# triangle's UV island, around the hit. No baked scrap tint or unrelated texture tile.
	var chart: PackedVector2Array = patch["uv"]
	var w: Vector3 = (patch["weights"] as Vector3).clamp(Vector3.ZERO, Vector3.ONE)
	w /= maxf(w.x + w.y + w.z, 0.001)
	var bounds := baked.get_aabb()
	var colors: PackedColorArray = patch["colors"]
	var painted_colors := PackedColorArray()
	if not colors.is_empty(): painted_colors.resize(points.size())
	var uv := PackedVector2Array()
	uv.resize(points.size())
	for i in points.size():
		var u := clampf((points[i].x - bounds.position.x) / maxf(bounds.size.x, 0.001), 0, 1)
		var v := clampf((points[i].z - bounds.position.z) / maxf(bounds.size.z, 0.001), 0, 1) * (1.0 - u)
		var bary := w.lerp(Vector3(1.0 - u - v, u, v), 0.55)
		uv[i] = chart[0] * bary.x + chart[1] * bary.y + chart[2] * bary.z
		if not colors.is_empty(): painted_colors[i] = colors[0] * bary.x + colors[1] * bary.y + colors[2] * bary.z
	var mesh := ArrayMesh.new()
	arrays[Mesh.ARRAY_TEX_UV] = uv
	if not painted_colors.is_empty(): arrays[Mesh.ARRAY_COLOR] = painted_colors
	arrays[Mesh.ARRAY_INDEX] = outside
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, baked.surface_get_arrays(1))
	if not inside.is_empty():
		arrays[Mesh.ARRAY_INDEX] = inside
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func _scrap_data(part: Node3D, source, card_site: Vector3, fallback: Vector3, card_length: float) -> Dictionary:
	var mi := _piece_mesh(part)
	if mi == null: return {}
	var l: float = source.hull.L
	var hint: Vector3 = source.hull.c + Basis(Vector3.UP, -PI * 0.5) * card_site * (l / card_length)
	var patch := FRAGMENTS.paint_patch(source, hint, Vector3.UP)
	if patch.is_empty():
		# A real ring has empty space between its panes. Use the nearest plating to
		# the same cell, rather than copying another piece's colour or a flat fallback tint.
		var contact: Dictionary = source.hull.contact_surface(hint, Vector3.UP, true)
		if not contact.is_empty(): patch = FRAGMENTS.paint_patch(source, contact.p, contact.n)
	if patch.is_empty():
		var axis: Vector3 = (fallback - source.hull.c).normalized()
		patch = FRAGMENTS.paint_patch(source, fallback, axis if not axis.is_zero_approx() else Vector3.UP)
	if patch.is_empty(): return {}
	var mesh := _painted_mesh(mi.mesh, patch)
	if mesh == null: return {}
	return {"mesh": mesh, "surface": patch["material"], "skin": _cold_shell(patch["material"]), "uv": patch["uv"]}


static func _dress_scrap(part: Node3D, source, spec: Dictionary, fallback: Vector3,
		card_length: float, edge: ShaderMaterial) -> bool:
	var paints: Dictionary = source.get_meta("pilot_scrap_paint", {})
	var data: Dictionary = paints.get(spec["path"], {})
	# A direct draw without a scheduled cut (tests and the no-cut fallback) can still bind live paint.
	if not paints.has(spec["path"]): data = _scrap_data(part, source, spec["site"], fallback, card_length)
	if data.is_empty(): return false
	_mount_scrap(part, data, edge)
	return true


static func _mount_scrap(part: Node3D, data: Dictionary, edge: ShaderMaterial) -> void:
	var mi := _piece_mesh(part)
	var mesh: ArrayMesh = data["mesh"]
	mi.mesh = mesh
	mi.set_surface_override_material(0, data["skin"])
	for i in range(1, mesh.get_surface_count()):
		mi.set_surface_override_material(i, edge)
	part.set_meta("pilot_paint_uv", data["uv"])
	part.set_meta("pilot_paint_source", data["surface"])


class Fracture extends Node3D:
	var fx: Node3D
	var born: float
	var drag: float
	var travel: float
	var inherited: Vector3
	var rows: Array = []

	func _process(_dt: float) -> void:
		var age := maxf(0.0, float(fx.now) - born)
		position = inherited * age
		for row in rows:
			var t := maxf(0.0, age - float(row["release_seconds"]))
			var part: Node3D = row["node"]
			part.position = row["pivot"] + row["velocity"] * ((1.0 - exp(-drag * t)) / drag * travel)
			var spin: Vector3 = row["spin"] * t
			# Blender applies X, then Y, then Z. Keep their order after converting the axes to Y-up.
			part.basis = Basis(Vector3.UP, spin.y) * Basis(Vector3.BACK, spin.z) * Basis(Vector3.RIGHT, spin.x)
			if row.has("scale"):
				part.scale = Vector3.ONE * float(row["scale"])
				part.visible = age >= float(row["release_seconds"])


static func _packed_piece(path: String, source = null) -> PackedScene:
	if source != null:
		var data: Dictionary = source.get_meta("pilot_scrap_paint", {}).get(path, {})
		if data.has("pack"): return data["pack"] as PackedScene
	if ResourceLoader.exists(DIR + path, "PackedScene"):
		return load(DIR + path) as PackedScene
	return null


# Draw the shared card, seam ribbon and the finishes on real debris formats
# under the battle load cover. Keep their resources after the stand-ins leave.
static func warm_draws(fx, parent: Node3D) -> Array[Resource]:
	var card := MeshInstance3D.new()
	card.name = "PilotWarmCard"
	card.mesh = fx.pictures().quad
	var baked := card_material(fx, bindings(SUNWARD, "flash"))
	baked.set_shader_parameter("born", fx.now)
	baked.set_shader_parameter("intensity", 0.01)
	baked.set_shader_parameter("extent", 0.5 * fx.unit)
	card.material_override = baked
	card.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(card)
	var tell := MeshInstance3D.new()
	tell.name = "PilotWarmTell"
	tell.mesh = seam_mesh(PackedVector3Array([Vector3.LEFT, Vector3.RIGHT]))
	var seam := tell_material(fx)
	seam.set_shader_parameter("opening", Vector2(fx.now - 0.5, fx.now))
	seam.set_shader_parameter("half_span", 1.0)
	tell.material_override = seam
	tell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(tell)
	var edge := _piece_finish(fx, false, true)
	var glass_edge := _piece_finish(fx, true, true)
	var kept: Array[Resource] = [baked, seam, edge, glass_edge]
	var first_pieces: Array[String] = []
	for key in [SUNWARD, GLASS]:
		var pieces: Array = event(key).get("pieces", [])
		first_pieces.append(str(pieces[0]["path"]) if not pieces.is_empty() else "")
	first_pieces.append(GLASS_RIBS[0])
	for i in first_pieces.size():
		if first_pieces[i].is_empty(): continue
		var pack := _packed_piece(first_pieces[i])
		if pack == null: continue
		var part := pack.instantiate() as Node3D
		part.name = ["PilotWarmPlate", "PilotWarmPane", "PilotWarmRib"][i]
		part.position = Vector3(i - 1, 2, 0) * fx.unit
		var mi := _piece_mesh(part)
		if mi != null: mi.set_surface_override_material(1, edge if i == 0 else glass_edge)
		kept.append(pack)
		# The native PBR shader lives as long as a material with its feature set.
		for mesh in [part] + part.find_children("*", "MeshInstance3D", true, false):
			if mesh is MeshInstance3D and mesh.mesh != null:
				for si in mesh.mesh.get_surface_count():
					var material: Material = mesh.get_active_material(si)
					if material != null and material not in kept: kept.append(material)
		parent.add_child(part)
	return kept


static func _scrap_specs(key: String) -> Array:
	var baked: Array = event(key).get("pieces", [])
	var specs: Array = []
	for i in baked.size():
		if key == GLASS and i % 4 == 3: continue
		var spec: Dictionary = baked[i]
		specs.append(spec.merged({"spin": _card(spec["spin_rad"]), "site": _card(spec["pivot_card"]), "rib": false}))
	if key == GLASS and not baked.is_empty():
		for i in GLASS_RIBS.size():
			specs.append({"path": GLASS_RIBS[i], "spin": Vector3(1.9 - i, 0.9 + i, -1.6), "site": Vector3(0.1, 0.0, (i - 1) * 0.38), "rib": true})
	return specs


# Rechart one mesh at a time during the tell. Only cache mesh/material resources,
# not a second ship tree. The death's power queue has already installed the paint.
static func prepare_scrap(source, key: String, deadline: int) -> bool:
	var paints: Dictionary = source.get_meta("pilot_scrap_paint", {})
	var specs := _scrap_specs(key)
	var length := float(event(key).get("card_length", 1.0))
	var fallback: Vector3 = source.hull.c
	for i in range(paints.size(), specs.size()):
		if Time.get_ticks_usec() >= deadline: break
		var spec: Dictionary = specs[i]
		var pack := _packed_piece(spec["path"])
		var part := pack.instantiate() as Node3D if pack != null else null
		var data := _scrap_data(part, source, spec["site"], fallback, length) if part != null else {}
		if not data.is_empty(): data["pack"] = pack
		paints[spec["path"]] = data
		if part != null: part.free()
	source.set_meta("pilot_scrap_paint", paints)
	return paints.size() == specs.size()


# Keep the single physical no-cut fallback, with the same paint at the actual contact
# if the ship still has a source mesh. Callers keep the old fallback for a missing mesh.
static func no_cut_scrap(fx, source, key: String, frame: Transform3D, p: Vector3, vel: Vector3, size: float) -> bool:
	var specs := _scrap_specs(key)
	if specs.is_empty(): return false
	var local := frame.affine_inverse() * p
	var hint := (local - Vector3(source.hull.c)).normalized()
	var hit: Dictionary = source.hull.contact_surface(local, hint, true)
	if hit.is_empty(): return false
	var patch := FRAGMENTS.paint_patch(source, hit.p, hit.n)
	if patch.is_empty(): return false
	var pack := _packed_piece(specs[0]["path"], source)
	if pack == null: return false
	var part := pack.instantiate() as Node3D
	var mi := _piece_mesh(part)
	var mesh := _painted_mesh(mi.mesh, patch) if mi != null else null
	if mesh == null:
		part.free()
		return false
	_mount_scrap(part, {"mesh": mesh, "skin": _cold_shell(patch["material"]), "surface": patch["material"], "uv": patch["uv"]},
		_piece_finish(fx, key == GLASS, true))
	part.set_meta("pilot_fallback_scrap", key)
	var holder := Node3D.new()
	fx.add_child(holder)
	var scale := size / maxf(mesh.get_aabb().get_longest_axis_size(), 0.001)
	holder.global_transform = Transform3D(frame.basis.orthonormalized().scaled(Vector3.ONE * scale), frame * hit.p)
	var cast := Fracture.new()
	cast.fx = fx
	cast.born = fx.now
	cast.drag = 1.25
	cast.travel = 1.0
	cast.inherited = holder.global_basis.inverse() * vel
	cast.add_child(part)
	cast.rows.append({"node": part, "pivot": Vector3.ZERO, "velocity": Vector3(hit.n) * 0.5,
		"spin": Vector3(1.3, 0.5, -0.8), "release_seconds": 0.0})
	holder.add_child(cast)
	fx.later(fx.now + 4.0, fx.free_effect.bind(weakref(holder)))
	return true


# These are the small flying pieces only. The real cut still owns the large panes and the wreck.
static func glass_scrap(fx, source, frame: Transform3D, contact: Vector3, normal: Vector3, inherited: Vector3) -> bool:
	var L: float = source.hull.L
	var event_row := event(GLASS)
	var specs := _scrap_specs(GLASS)
	if specs.is_empty() or L <= 0.0: return false
	var cast := Fracture.new()
	cast.name = &"pilot_glasswright_scrap"
	cast.fx = fx
	cast.born = fx.now
	cast.drag = 1.25
	cast.travel = 0.55 if fx.reduce_motion else 1.0
	var k := L * SCRAP_LENGTH / float(event_row["card_length"])
	var pose := frame.basis.orthonormalized()
	var out := normal.normalized()
	var side := out.cross(Vector3.UP if absf(out.y) < 0.90 else Vector3.RIGHT).normalized()
	var up := side.cross(out)
	var edge := _piece_finish(fx, true, true)
	for i in specs.size():
		var spec: Dictionary = specs[i]
		var pack := _packed_piece(spec["path"], source)
		if pack == null: continue
		var part := pack.instantiate() as Node3D
		if part == null: continue
		if not _dress_scrap(part, source, spec, frame.affine_inverse() * contact, float(event_row["card_length"]), edge):
			part.free()
			continue
		cast.add_child(part)
		part.set_meta("pilot_piece", spec["path"])
		var size := 1.15 if spec["rib"] else [1.35, 0.95, 0.62][i % 3] as float
		var fan := (fposmod(float(i) * 0.618, 1.0) * 2.0 - 1.0) * 1.22
		var tilt := (fposmod(float(i) * 0.382, 1.0) * 2.0 - 1.0) * 0.46
		var v := pose.inverse() * (out * cos(fan) + side * sin(fan) + up * tilt).normalized()
		var speed := (0.32 + (1.35 - size) * 0.19 + float(i % 4) * 0.016) * L / k
		cast.rows.append({"node": part, "pivot": Vector3.ZERO, "velocity": v * speed,
			"spin": spec["spin"] * (0.65 if fx.reduce_motion else 1.0), "scale": size,
			"release_seconds": float(i % 7) * 0.019})
	if cast.rows.is_empty():
		cast.free()
		return false
	var holder := Node3D.new()
	fx.add_child(holder)
	holder.global_transform = Transform3D(pose.scaled(Vector3.ONE * k), contact)
	cast.inherited = holder.global_transform.basis.inverse() * inherited
	holder.add_child(cast)
	cast._process(0.0)
	if source.has_meta("pilot_scrap_paint"): source.remove_meta("pilot_scrap_paint")
	fx.later(fx.now + 4.0, fx.free_effect.bind(weakref(holder)))
	return true


static func fracture(fx, source, key: String, ship_frame: Transform3D, inherited: Vector3, contact: Vector3,
		default_pilot_layer := false) -> bool:
	if key != SUNWARD: return false   # The glass spray has its own staged release.
	var length_world: float = source.hull.L
	var e := event(key)
	var pieces := _scrap_specs(key)
	if (not default_pilot_layer and not SWITCH.on("debris")) or pieces.is_empty() or length_world <= 0.0:
		return false
	var packed: Array[PackedScene] = []
	for spec in pieces:
		var scene := _packed_piece(str(spec["path"]), source)
		if scene == null:
			return false
		packed.append(scene)
	var holder := Node3D.new()
	holder.name = "pilot_" + key
	fx.add_child(holder)
	# Invert the quarter turn from the hull into the Blender card, then undo its length normalization.
	# Sunward's main wreck is the actual hull cut, not a second hull made from the old pilot card.
	# Keep all twelve authored plates as small flying scrap, rooted at the real bite.
	var size := length_world * SCRAP_LENGTH
	var card_to_ship := Basis(Vector3.UP, -PI * 0.5).scaled(Vector3.ONE * size / float(e["card_length"]))
	holder.global_transform = Transform3D(ship_frame.basis.orthonormalized() * card_to_ship, contact)
	var cast := Fracture.new()
	cast.fx = fx
	cast.born = fx.now
	cast.drag = float(e["drag"])
	cast.travel = (0.5 if fx.reduce_motion else 1.0) * float(e["travel"])
	cast.inherited = holder.global_transform.basis.inverse() * inherited
	holder.add_child(cast)
	# The GLBs supply the fracture geometry. Their early bake's glowing materials are not the live death finish.
	var edge := _piece_finish(fx, false, true)
	for i in pieces.size():
		var spec: Dictionary = pieces[i]
		var part := packed[i].instantiate() as Node3D
		if not _dress_scrap(part, source, spec, ship_frame.affine_inverse() * contact, float(e["card_length"]), edge):
			part.free()
			continue
		cast.add_child(part)
		part.set_meta("pilot_piece", spec["path"])
		cast.rows.append({"node": part, "pivot": _card(spec["pivot_card"]) * 0.35, "velocity": _card(spec["velocity_card"]),
			"spin": _card(spec["spin_rad"]), "release_seconds": spec["release_seconds"]})
	if cast.rows.is_empty():
		holder.free()
		return false
	cast._process(0.0)
	if source.has_meta("pilot_scrap_paint"): source.remove_meta("pilot_scrap_paint")
	fx.later(fx.now + 4.0, fx.free_effect.bind(weakref(holder)))
	return true
