# Issue 2464 (playtest Nov 30, D3): the move-planning ghost is the ship's own hull, see-through, not a blob.
# Ryan: "the ghost for movement planning is just a blob, not true to each ship". The old ghost drew an outline shell with
# BaseMaterial3D grow, which pushes vertices out in the mesh's own units; hull meshes are about 1 unit long and the view
# scales them up by the class length, so the shell grew by 2 to 6 world units and swallowed the hull in a pale lump.
#
# This ghost is two passes on the same meshes, both cheap enough for every class:
# 1. a depth-only pass (draws nothing, writes depth), so only the hull's nearest surface shows and its inner parts never
#    stack up into a milky fill; both passes draw after every other see-through thing, so the depth they write cuts
#    nothing else out;
# 2. the look: a faction-neutral pale blue whose strength follows the surface (faint where it faces the camera, bright at
#    the silhouette and along panel edges that turn away, plus a fixed key light for form), so the hull's real outline,
#    guns and fins read from camera 170 and its facing shows in its own shape.
# Nothing here depends on the hull's scale, so a frigate and a capital get the same line weight.

const LINE_STYLE := preload("res://render/line_style.gd")   # issue 2464 (RC9): the ghost's colour is the "ghost" role

const DEPTH_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_always, cull_back, shadows_disabled, fog_disabled;
void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = 0.0;
}
"""

const LOOK_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
uniform vec3 tint = vec3(1.0);
uniform float body = 0.05;   // strength where the hull faces the camera
uniform float rim = 1.0;     // strength at the silhouette (the role's strength)
uniform float fade = 1.0;
void fragment() {
	// abs: the view mirrors most hulls in z, which can turn their normals inward; either side reads the same
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float edge = pow(1.0 - facing, 3.0);
	// a fixed key light in view space, from above and to the left, so plates and decks keep their form
	vec3 key = normalize(vec3(-0.45, 0.75, 0.5));
	vec3 n = dot(NORMAL, VIEW) < 0.0 ? -NORMAL : NORMAL;
	float lit = 0.55 + 0.45 * clamp(dot(normalize(n), key), 0.0, 1.0);
	ALBEDO = tint * mix(lit, 1.25, edge);
	ALPHA = clamp(mix(body, rim, edge) * fade, 0.0, 1.0);
}
"""

const SKEEP := preload("res://render/shader_keep.gd")   # issue 1780: one compiled shader each per session


static func material() -> ShaderMaterial:
	var depth := ShaderMaterial.new()
	depth.shader = SKEEP.of(DEPTH_SHADER)
	# Artoo on PR 2473: the depth pass writes scene depth, so it must come after every other see-through draw, or a shield,
	# marker or hex fill behind the ghost would be cut out of its silhouette. The two passes draw last of all transparent
	# things (126 then 127, the top of the range): what is already drawn stays whole, and only the ghost's own look tests
	# against the depth it wrote. Opaque hulls still hide it as before.
	depth.render_priority = 126
	var look := ShaderMaterial.new()
	look.shader = SKEEP.of(LOOK_SHADER)
	look.render_priority = 127
	var c := LINE_STYLE.col("ghost")
	look.set_shader_parameter("tint", Vector3(c.r, c.g, c.b))
	look.set_shader_parameter("rim", c.a)
	depth.next_pass = look
	return depth


# a copy of the hull's meshes only (no lights, particles, decals, scripts or effect nodes), each drawn with mat
static func copy_hull(hull: Node3D, mat: Material) -> Node3D:
	var h: Node3D = hull.duplicate(0)
	for n in h.find_children("*", "", true, false):
		if String(n.name).begins_with("fx_"):
			n.queue_free()
		elif n is MeshInstance3D:
			var mi := n as MeshInstance3D
			mi.material_override = mat
			mi.material_overlay = null
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			for i in mi.get_surface_override_material_count():
				mi.set_surface_override_material(i, null)
		elif n is GeometryInstance3D or n is Light3D or n is GPUParticles3D or n is CPUParticles3D or n is Decal:
			n.queue_free()
	return h


# meshes the copy keeps (for checks)
static func mesh_count(n: Node) -> int:
	var c := 0
	for m in n.find_children("*", "MeshInstance3D", true, false):
		if not m.is_queued_for_deletion():
			c += 1
	return c
