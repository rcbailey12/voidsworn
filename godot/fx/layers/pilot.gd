extends RefCounted
# Refs #2533. The reviewed layer packs are shared by the staged death and impact paths.

const SWITCH := preload("res://fx/fx_layers.gd")
const SH := preload("res://fx/fx_shaders.gd")
const WEIGHT := preload("res://fx/weapon_weight.gd")
const DIR := "res://fx/atlases/layer_pilots/"
const SUNWARD := "sunward_death"
const GLASS := "glasswright_death"
const HIT := "sunward_heavy_hit"
const CHANNELS := {"atlas": "color", "motion": "flow", "thickness": "thickness"}
# Refs #2533. Linear paint, separate from the much brighter flash palette. The Glasswright shell colour is
# calibrated against the area-weighted I15_11 hull albedo, with its darker stained glass kept on the cut edge.
const PEARL_SHELL := Vector3(0.54, 0.46, 0.43)
const SEAM_GLASS := Vector3(0.08, 0.12, 0.15)
const CHARRED_EDGE := Vector3(0.030, 0.024, 0.020)
const EMBER := Vector3(0.85, 0.18, 0.035)
const EMBER_SECONDS := 3.0
const GLINT_SECONDS := 0.40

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


static func event(key: String) -> Dictionary:
	if _events.is_empty():
		var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(DIR + "registry.json"))
		if doc is Dictionary:
			_events = doc.get("events", {})
	return _events.get(key, {})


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
	var row: Dictionary = event(key).get("maps", {}).get(layer, {})
	if row.is_empty():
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


# The pilot camera baked +U along the jet. Rotate the card in projected space and put the measured bake origin on
# the true contact, without mirroring the flow vectors. Scorch instead rides a plane tangent to the contacted metal.
static func _shader() -> String:
	return SH.DEATH_FLIPBOOK.replace("varying float elapsed;", """
uniform vec2 pilot_origin = vec2(0.5);
uniform bool pilot_surface = false;
uniform bool pilot_death_scorch = false;
varying float elapsed;
""").replace("vec2 offset = (right * local.x * mix(1.0, 0.6, directional) + up * local.y) * size;",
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
	if (pilot_death_scorch) { ALBEDO *= mix(vec3(0.22), vec3(0.56, 0.32, 0.18), keep); }""")


static func draw(fx, key: String, layer: String, p: Vector3, normal: Vector3, at: float, width: float, life: float,
		power: float, pixels := 0.0, calm := false, src = null, parent: Node3D = null,
		velocity := Vector3.ZERO, frame = null) -> MeshInstance3D:
	if not SWITCH.on(layer) or not p.is_finite() or life <= 0.0:
		return null
	var surface := layer == "scorch"
	if surface and (not is_instance_valid(parent) or not parent.is_inside_tree()):
		return null
	var maps := bindings(key, layer)
	if maps.is_empty():
		return null
	var e := event(key)
	var kind: String = e["maps"][layer]["kind"]
	var make := func() -> ShaderMaterial:
		var m: ShaderMaterial = fx.mat(_shader(), 1, "#define ROUTE_BAKED\n", "layer pilot")
		for uniform in maps:
			m.set_shader_parameter(uniform, maps[uniform])
		return m
	var pic: MeshInstance3D
	var axis := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	if surface:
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
	m.set_shader_parameter("pilot_origin", Vector2(uv[0], uv[1]))
	m.set_shader_parameter("pilot_surface", surface)
	m.set_shader_parameter("pilot_death_scorch", surface and key == SUNWARD)
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("lifetime", life)
	m.set_shader_parameter("extent", width)
	m.set_shader_parameter("min_pixels", pixels)
	m.set_shader_parameter("tear_normal", axis)
	m.set_shader_parameter("directional", 1.0 if layer in ["smoke", "sparks"] else 0.0)
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("intensity", minf(power, 1.0) if calm else power)
	if layer in ["flash", "core"]:
		m.set_shader_parameter("soft_flash", 1.0 if calm else 0.0)
		m.set_shader_parameter("calm_intensity", 1.0)
		m.set_shader_parameter("fade_soft_opacity", true)
	fx.record_spawn(src, p, surface, frame)
	return pic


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
		float(m.get_shader_parameter("soft_flash")) > 0.0, src, null, Vector3.ZERO, frame)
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
	m.set_shader_parameter("pigment", (SEAM_GLASS if edge else PEARL_SHELL) if glass else CHARRED_EDGE)
	m.set_shader_parameter("ember_color", EMBER)
	m.set_shader_parameter("cool_seconds", GLINT_SECONDS if glass else EMBER_SECONDS)
	m.set_shader_parameter("metalness", (0.12 if edge else 0.58) if glass else 0.25)
	m.set_shader_parameter("rough", (0.28 if edge else 0.24) if glass else 0.84)
	m.set_shader_parameter("glass", glass)
	m.set_shader_parameter("cut_edge", edge)
	return m


static func _dress_piece(node: Node, edge: ShaderMaterial, shell: ShaderMaterial) -> void:
	if node is MeshInstance3D and node.mesh != null and node.mesh.get_surface_count() == 2:
		if shell != null:
			node.set_surface_override_material(0, shell)
		node.set_surface_override_material(1, edge)
	for child in node.get_children():
		_dress_piece(child, edge, shell)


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


static func fracture(fx, key: String, ship_frame: Transform3D, length_world: float, inherited: Vector3) -> bool:
	var e := event(key)
	var pieces: Array = e.get("pieces", [])
	if not SWITCH.on("debris") or pieces.is_empty() or length_world <= 0.0:
		return false
	var packed: Array[PackedScene] = []
	for spec in pieces:
		var path := DIR + str(spec["path"])
		if not ResourceLoader.exists(path, "PackedScene"):
			return false
		var scene := load(path) as PackedScene
		if scene == null:
			return false
		packed.append(scene)
	var holder := Node3D.new()
	holder.name = "pilot_" + key
	fx.add_child(holder)
	# Invert the quarter turn from the hull into the Blender card, then undo its length normalization.
	var card_to_ship := Basis(Vector3.UP, -PI * 0.5).scaled(Vector3.ONE * length_world / float(e["card_length"]))
	holder.global_transform = Transform3D(ship_frame.basis.orthonormalized() * card_to_ship, ship_frame.origin)
	var cast := Fracture.new()
	cast.fx = fx
	cast.born = fx.now
	cast.drag = float(e["drag"])
	cast.travel = (0.5 if fx.reduce_motion else 1.0) * float(e["travel"])
	cast.inherited = holder.global_transform.basis.inverse() * inherited
	holder.add_child(cast)
	# The GLBs supply the fracture geometry. Their early bake's glowing materials are not the live death finish.
	var glass: bool = e.get("faction") == "ithar"
	var edge := _piece_finish(fx, glass, true)
	var shell := _piece_finish(fx, true, false) if glass else null
	for i in pieces.size():
		var spec: Dictionary = pieces[i]
		var part := packed[i].instantiate() as Node3D
		cast.add_child(part)
		_dress_piece(part, edge, shell)
		part.set_meta("pilot_piece", spec["path"])
		cast.rows.append({"node": part, "pivot": _card(spec["pivot_card"]), "velocity": _card(spec["velocity_card"]),
			"spin": _card(spec["spin_rad"]), "release_seconds": spec["release_seconds"]})
	cast._process(0.0)
	fx.later(fx.now + 4.0, fx.free_effect.bind(weakref(holder)))
	return true
