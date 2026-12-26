shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
uniform vec3 tint = vec3(1.0);
uniform float body = 0.05;   // strength where the hull faces the camera
uniform float rim = 1.0;     // strength at the silhouette (the role's strength)
uniform float fade = 1.0;
void fragment() {
	// abs: the view mirrors most hulls in z, which can turn their normals inward; either side reads the same
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float edge = pow(max(1.0 - facing, 0.0), 3.0);
	// a fixed key light in view space, from above and to the left, so plates and decks keep their form
	vec3 key = normalize(vec3(-0.45, 0.75, 0.5));
	vec3 n = dot(NORMAL, VIEW) < 0.0 ? -NORMAL : NORMAL;
	float lit = 0.55 + 0.45 * clamp(dot(normalize(n), key), 0.0, 1.0);
	ALBEDO = tint * mix(lit, 1.25, edge);
	ALPHA = clamp(mix(body, rim, edge) * fade, 0.0, 1.0);
}
