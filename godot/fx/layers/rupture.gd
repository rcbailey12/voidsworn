extends RefCounted
# Refs #2827. Common material and placement for the Chorus wound, tear and wet ejecta.
const SWITCH := preload("res://fx/fx_layers.gd")
const DIR := "res://fx/atlases/death/chorus/"
const MAPS := {
	"tissue_tear": ["atlas", "flow", "thickness"],
	"ichor_jet": ["atlas", "flow", "thickness"],
	"wound_lip": ["atlas", "normal_map", "roughness_map"],
}
const FILES := {"atlas": "color", "flow": "flow", "thickness": "thickness",
	"normal_map": "normal", "roughness_map": "roughness"}
const BONE_KIT := "res://fx/munition_bodies/chorus_bolt.glb"
const BONE_PART := "chorus_bolt_spur_bone"

const BONE := """
shader_type spatial;
render_mode shadows_disabled;
global uniform float scene_t;
uniform sampler2D bone_map : source_color, filter_linear_mipmap;
uniform vec3 pigment;
uniform vec3 velocity;
uniform vec3 center;
uniform float born;
uniform float lifetime = 1.0;

void vertex() {
	float age = clamp(scene_t - born, 0.0, lifetime);
	float a = age * 5.7;
	mat3 spin = mat3(vec3(cos(a), 0.0, sin(a)), vec3(0.0, 1.0, 0.0), vec3(-sin(a), 0.0, cos(a)));
	VERTEX = spin * (VERTEX - center) + center + inverse(mat3(MODEL_MATRIX)) * velocity * age;
	NORMAL = spin * NORMAL;
}

void fragment() {
	if (scene_t < born) { discard; }
	vec3 colour = texture(bone_map, UV).rgb;
	ALBEDO = pigment * mix(0.42, 1.15, sqrt(dot(colour, vec3(0.2126, 0.7152, 0.0722))));
	ROUGHNESS = 0.57;
	SPECULAR = 0.28;
	EMISSION = vec3(0.0);
}
"""

const SURFACE := """
shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha, shadows_disabled;
global uniform float scene_t;
uniform sampler2D atlas : source_color, filter_linear, repeat_disable;
#ifdef LIP
uniform sampler2D normal_map : hint_normal, filter_linear, repeat_disable;
uniform sampler2D roughness_map : filter_linear, repeat_disable;
#else
uniform sampler2D flow : filter_linear, repeat_disable;
uniform sampler2D thickness : filter_linear, repeat_disable;
#endif
uniform vec3 pigment;
uniform float born;
uniform float lifetime = 1.0;
uniform vec3 velocity;
uniform float specular_level = 0.45;
uniform float surface_roughness = 0.32;
uniform float first_frame = 0.0;
uniform float last_frame = 15.0;

void vertex() {
	float age = clamp(scene_t - born, 0.0, lifetime);
	VERTEX += inverse(mat3(MODEL_MATRIX)) * velocity * age;
}

void fragment() {
	float t = clamp((scene_t - born) / lifetime, 0.0, 1.0);
	float frame = mix(first_frame, last_frame, t);
	float i = floor(frame);
	float j = min(i + 1.0, last_frame);
	vec2 texel = 2.0 / vec2(textureSize(atlas, 0));
	vec2 uv = mix(texel, vec2(1.0) - texel, UV);
	vec2 tile_a = vec2(mod(i, 4.0), floor(i / 4.0));
	vec2 tile_b = vec2(mod(j, 4.0), floor(j / 4.0));
	vec2 a = (tile_a + uv) * 0.25;
	vec2 b = (tile_b + uv) * 0.25;
	float sub = fract(frame);
#ifndef LIP
	vec2 motion = (texture(flow, a).rg * 2.0 - 1.0) * (32.0 / 255.0);
	a = (tile_a + clamp(uv - motion * sub, texel, vec2(1.0) - texel)) * 0.25;
	b = (tile_b + clamp(uv + motion * (1.0 - sub), texel, vec2(1.0) - texel)) * 0.25;
	float depth = mix(texture(thickness, a).r, texture(thickness, b).r, sub);
	ROUGHNESS = surface_roughness + 0.14 * (1.0 - depth);
#else
	NORMAL_MAP = mix(texture(normal_map, a).rgb, texture(normal_map, b).rgb, sub);
	ROUGHNESS = mix(texture(roughness_map, a).r, texture(roughness_map, b).r, sub);
#endif
	vec4 body = mix(texture(atlas, a), texture(atlas, b), sub);
	if (scene_t < born || body.a < 0.055) { discard; }
	ALBEDO = pigment * body.rgb;
	METALLIC = 0.0;
	SPECULAR = specular_level;
	EMISSION = vec3(0.0);
#ifdef LIP
	ALPHA = body.a;
#else
	ALPHA = body.a * (1.0 - smoothstep(0.72, 1.0, t));
#endif
}
"""


static func enabled() -> bool:
	# The whole recipe replaces the legacy contact and death. A partial switch must leave that fallback in place.
	return SWITCH.on("core") and SWITCH.on("debris") and SWITCH.on("scorch")


static func palette(style: Dictionary) -> Dictionary:
	if style.get("style") != "rupture":
		return {}
	for key in ["tissue", "bone", "ichor"]:
		if not style.get(key) is Color:
			return {}
	return style


static func _material(fx, asset: String) -> ShaderMaterial:
	var m: ShaderMaterial = fx.mat(SURFACE, 0, "#define LIP\n" if asset == "wound_lip" else "", "Chorus rupture")
	for slot in MAPS[asset]:
		var path := DIR + asset + "_" + str(FILES[slot]) + ".png"
		if ResourceLoader.exists(path, "Texture2D"):
			m.set_shader_parameter(slot, load(path))
	return m


# Tests inspect the material actually assigned to a draw, including the neutral data channels.
static func bound(m: ShaderMaterial, asset: String) -> bool:
	if m == null:
		return false
	if asset == "bone_chip":
		return m.get_shader_parameter("bone_map") is Texture2D
	if not MAPS.has(asset):
		return false
	var colour := m.get_shader_parameter("atlas") as Texture2D
	if colour == null or colour.get_width() != colour.get_height() or colour.get_width() % 4 != 0:
		return false
	for slot in MAPS[asset]:
		var tex := m.get_shader_parameter(slot) as Texture2D
		var path := DIR + asset + "_" + str(FILES[slot]) + ".png"
		if tex == null or tex.get_size() != colour.get_size() or tex.resource_path != path:
			return false
	return true


static func warm_mats(fx, assets: Array) -> Array:
	var out := []
	for asset: String in assets:
		out.append(_material(fx, asset))
	return out


static func _bone_mesh(fx) -> Mesh:
	if fx.dstate.has("rupture_bone_mesh"):
		return fx.dstate["rupture_bone_mesh"]
	var scene := load(BONE_KIT) as PackedScene
	if scene == null:
		return null
	var state := scene.get_state()
	for i in state.get_node_count():
		if state.get_node_name(i) != BONE_PART:
			continue
		for p in state.get_node_property_count(i):
			if state.get_node_property_name(i, p) == &"mesh":
				var mesh := state.get_node_property_value(i, p) as Mesh
				fx.dstate["rupture_bone_mesh"] = mesh
				return mesh
	return null


static func bone_material(fx) -> ShaderMaterial:
	var mesh := _bone_mesh(fx)
	var m: ShaderMaterial = fx.mat(BONE, 0, "", "Chorus bone chip")
	if mesh != null and mesh.get_surface_count() > 0:
		var paint := mesh.surface_get_material(0) as StandardMaterial3D
		if paint != null:
			m.set_shader_parameter("bone_map", paint.albedo_texture)
	return m


static func bone(fx, colour: Color, p: Vector3, axis: Vector3, length: float, at: float,
		life: float, velocity: Vector3) -> MeshInstance3D:
	var m := bone_material(fx)
	if not bound(m, "bone_chip"):
		return null
	var mesh := _bone_mesh(fx)
	var bounds := mesh.get_aabb()
	m.set_shader_parameter("pigment", Vector3(colour.r, colour.g, colour.b))
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("lifetime", life)
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("center", bounds.get_center())
	var node := _spawn(fx, "bone", "bone_chip", mesh, m, p, axis, Vector3.UP, at, life, velocity, null)
	node.scale *= length / maxf(0.001, bounds.size.length())
	return node


static func draw(fx, part: String, asset: String, colour: Color, p: Vector3, axis: Vector3, up: Vector3,
		size: Vector2, at: float, life: float, velocity := Vector3.ZERO, parent: Node3D = null,
		frames := Vector2(0.0, 15.0), centered := false) -> MeshInstance3D:
	if not p.is_finite() or axis.length_squared() < 0.00001 or life <= 0.0:
		return null
	var m := _material(fx, asset)
	if not bound(m, asset):
		return null
	m.set_shader_parameter("pigment", Vector3(colour.r, colour.g, colour.b))
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("lifetime", life)
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("first_frame", frames.x)
	m.set_shader_parameter("last_frame", frames.y)
	m.set_shader_parameter("surface_roughness", 0.21 if asset == "ichor_jet" else 0.37)
	var mesh := QuadMesh.new()
	mesh.size = size
	# The moving bakes start at the left edge. The lip is centred on the wound contact.
	mesh.center_offset.x = 0.0 if centered else size.x * 0.40
	return _spawn(fx, part, asset, mesh, m, p, axis, up, at, life, velocity, parent)


static func _spawn(fx, part: String, asset: String, mesh: Mesh, m: ShaderMaterial, p: Vector3, axis: Vector3,
		up: Vector3, at: float, life: float, velocity: Vector3, parent: Node3D) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = "Rupture_" + part
	node.mesh = mesh
	node.material_override = m
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.extra_cull_margin = velocity.length() * life
	node.set_meta("rupture_part", part)
	node.set_meta("rupture_asset", asset)
	(parent if is_instance_valid(parent) else fx).add_child(node)
	place(node, p, axis, up)
	if part != "wreck_lip":
		fx.later(at + life, _expire.bind(weakref(node)))
	return node


static func _expire(ref: WeakRef) -> void:
	var node := ref.get_ref() as Node
	if is_instance_valid(node):
		node.queue_free()


static func place(node: Node3D, p: Vector3, axis: Vector3, up: Vector3) -> void:
	var x := axis.normalized()
	var y := up.slide(x)
	if y.length_squared() < 0.0001:
		y = (Vector3.UP if absf(x.y) < 0.9 else Vector3.RIGHT).slide(x)
	y = y.normalized()
	node.global_transform = Transform3D(Basis(x, y, x.cross(y)), p)


# The core's attached strands follow both torn faces until the atlas reaches its snap frame.
static func bridge(fx, node: MeshInstance3D, a: Node3D, a_local: Vector3, b: Node3D, b_local: Vector3) -> void:
	if node == null:
		return
	var links: Array = fx.dstate.get_or_add("rupture_links", [])
	links.append([weakref(node), weakref(a), a_local, weakref(b), b_local])


static func follow_hull(fx, node: MeshInstance3D, pose: Callable) -> void:
	if node != null:
		var links: Array = fx.dstate.get_or_add("rupture_hull_links", [])
		links.append([weakref(node), pose, pose.call().affine_inverse() * node.global_transform])


static func update(fx) -> void:
	var links: Array = fx.dstate.get("rupture_links", [])
	for i in range(links.size() - 1, -1, -1):
		var link: Array = links[i]
		var card := (link[0] as WeakRef).get_ref() as MeshInstance3D
		var a := (link[1] as WeakRef).get_ref() as Node3D
		var b := (link[3] as WeakRef).get_ref() as Node3D
		if not is_instance_valid(card) or card.is_queued_for_deletion() or not is_instance_valid(a) or not is_instance_valid(b):
			if is_instance_valid(card): card.queue_free()
			links.remove_at(i)
			continue
		var p := a.to_global(link[2])
		var q := b.to_global(link[4])
		var delta := q - p
		if delta.length_squared() < 0.0001:
			continue
		place(card, (p + q) * 0.5, delta, Vector3.UP)
		var card_mesh := card.mesh as QuadMesh
		card_mesh.size.x = maxf(delta.length() * 1.18, card_mesh.size.y * 1.6)
	var hull_links: Array = fx.dstate.get("rupture_hull_links", [])
	for i in range(hull_links.size() - 1, -1, -1):
		var link: Array = hull_links[i]
		var card := (link[0] as WeakRef).get_ref() as MeshInstance3D
		if not is_instance_valid(card) or card.is_queued_for_deletion():
			hull_links.remove_at(i)
			continue
		var frame: Transform3D = link[1].call()
		if not frame.is_finite():
			card.queue_free()
			hull_links.remove_at(i)
		else:
			card.global_transform = frame * link[2]
