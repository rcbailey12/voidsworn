extends DirectionalLight3D
# Issue 362 (battle camera readability): the hulls' rim light. render/look.gd rim_light() puts one beside the key light.
#
# What it does: a back light from almost straight behind the ships as the camera sees them: from the camera's own line of
# sight, tipped up by `alpha` degrees (LOOK.RIM), so it shines back toward the camera from just below the far side of the
# ship. Only the faces along a hull's far outline face both the light and the camera, and they catch it at a grazing angle,
# where a surface's specular is strongest (Fresnel): a bright edge. A dark hull (Sunward black iron, Eclipse violet-black)
# then keeps an outline against the darkest sky. Flat decks and discs face away from it, so they are not lit (the first
# try, a light from behind and above, mirrored on every flat top and burnt the Glasswright Ark out: issue 362 calibration).
# Its diffuse share is kept low and its specular share high (Light3D light_specular). It follows the camera every frame,
# so the edge stays on the outline wherever the player turns or tips the view.
#
# What it lights: only surfaces on render layer LOOK.RIM_LAYER. This node puts every hull surface on that layer when it
# enters the scene: a surface whose material came from LOOK.hull (meta "look_hull"), or a damaged or dying hull material
# made from one (meta "fx_hull_source"). A wreck (render/dead_wreck.gd) is the exception and takes neither rim. Rocks, the
# planet, the board and every effect keep their light as before (the effects are unshaded and never see lights anyway). No
# shadows, no new shader: a directional light is a uniform in the shaders the scene already has.

const LOOK := preload("res://render/look.gd")
const MESH_WATCH := preload("res://render/mesh_watch.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const DEAD := preload("res://render/dead_wreck.gd")

const FRONT_NEAR_R := 35.0
const FRONT_FAR_R := 150.0
const FRONT_NEAR_SHARE := 0.035
const FRONT_FAR_SHARE := 0.080
const FRONT_NEAR_SPEC_PROD := 0.058
const FRONT_FAR_SPEC_PROD := 0.084
const FRONT_FALLBACK_R := 170.0

var _cfg := {}
# issue 601: the soft rim light (LookRimSoft) lights only the stack-painted surfaces, with RIM soft of the specular
var soft := false
var front := false   # issue 3062: the front fill (LOOK.FRONT), from just above and behind the camera
var _soft_seen := false
var _last_front_radius := -1.0
var _last_front_key_e := -1.0
# Issue 3062 (R554 item 2): the board's landmark (LOOK.landmark_rig). A share of its colour, and a turn of the light toward
# it (around the vertical, at most `_lm_turn` degrees) so the bright edge sits on the landmark's side when the landmark is
# beyond the ships. `_lm_pos` a point landmark (the dead-star well), `_lm_dir` a far one (a planet); neither on open boards.
var _lm_col := Color.WHITE
var _lm_mix := 0.0
var _lm_turn := 0.0
var _lm_pos := Vector3.INF
var _lm_dir := Vector3.ZERO


func _ready() -> void:
	configure()
	MESH_WATCH.listen(get_tree(), _mark)   # issue 1204: the one shared new-mesh watcher, looked at once per frame
	_mark_tree(get_parent())
	_follow()


func configure() -> void:
	if front:
		_configure_front()
		return
	_cfg = LOOK.rim_of()
	light_color = (_cfg.get("color", Color(0.85, 0.9, 1.0)) as Color).lerp(_lm_col, clampf(_lm_mix, 0.0, 1.0))
	light_energy = float(_cfg.get("energy", 0.35)) * (float(_cfg.get("soft_energy", 1.0)) if soft else 1.0)
	# Fog ignores the hull mask. A rim tune may change surface energy, not the accepted fog budget.
	light_volumetric_fog_energy = float(LOOK.RIM["energy"]) / light_energy if LOOK.ship_look_v2_enabled() and light_energy > 0.0 else 1.0
	light_specular = float(_cfg.get("spec", 8.0)) * (float(_cfg.get("soft", 0.25)) if soft else 1.0)
	light_cull_mask = LOOK.RIM_SOFT_LAYER if soft else LOOK.RIM_LAYER
	shadow_enabled = false
	visible = light_energy > 0.0 and (not soft or _soft_seen)


static func front_response(radius: float) -> Vector2:
	var k := smoothstep(FRONT_NEAR_R, FRONT_FAR_R, radius)
	var share := lerpf(FRONT_NEAR_SHARE, FRONT_FAR_SHARE, k)
	var spec := lerpf(FRONT_NEAR_SPEC_PROD, FRONT_FAR_SPEC_PROD, k) / maxf(share, 1e-4)
	return Vector2(share, spec)


func _update_front_for_radius(radius: float) -> void:
	var key_e := LOOK.key_energy()
	if _last_front_radius >= 0.0 and absf(radius - _last_front_radius) < 0.05 and is_equal_approx(key_e, _last_front_key_e):
		return
	var front_tune: Dictionary = LOOK.tune.get("front", {}) if LOOK.tune.get("front") is Dictionary else {}
	var resp := front_response(radius)
	var share := float(_cfg.get("share", resp.x)) if front_tune.has("share") else resp.x
	var spec := float(_cfg.get("spec", resp.y)) if front_tune.has("spec") else resp.y
	light_energy = share * key_e
	light_specular = spec
	visible = light_energy > 0.0
	_last_front_radius = radius
	_last_front_key_e = key_e


func _configure_front() -> void:
	_cfg = LOOK.front_of()
	light_color = LOOK.FILL_COL.lerp(_lm_col, clampf(_lm_mix, 0.0, 1.0))
	_last_front_radius = -1.0
	_last_front_key_e = -1.0
	_update_front_for_radius(FRONT_FALLBACK_R)
	light_volumetric_fog_energy = 0.0   # a camera light has no place in the fog
	light_cull_mask = LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER | LOOK.FRONT_LAYER
	shadow_enabled = false
	visible = light_energy > 0.0


func _process(_dt: float) -> void:
	_follow()


# Issue 3062: set by LOOK.landmark_rig on every battle build (a kept stage resets it with mix 0 and no landmark).
func set_landmark(col: Color, mix: float, turn_deg: float, pos := Vector3.INF, dir := Vector3.ZERO) -> void:
	_lm_col = col
	_lm_mix = mix
	_lm_turn = turn_deg
	_lm_pos = pos
	_lm_dir = dir
	configure()
	_follow()


# The landmark's bearing from the middle of the view (where the camera's line of sight meets the board plane), flat.
func _landmark_bearing(cam: Camera3D) -> Vector3:
	var d := Vector3.ZERO
	if _lm_pos != Vector3.INF:
		var o := cam.global_position
		var f := -cam.global_transform.basis.z
		var focus := o + f * (-o.y / f.y) if f.y < -0.05 else o + f * 170.0
		d = _lm_pos - focus
	elif not _lm_dir.is_zero_approx():
		d = _lm_dir
	d.y = 0.0
	return d.normalized() if d.length() > 0.001 else Vector3.ZERO


# The light sits along the camera's line of sight beyond the ships, tipped up by `alpha` degrees about the camera's right
# axis, and shines back toward the camera.
func _follow() -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null:
		return
	var b := cam.global_transform.basis
	var to_light := (-b.z).rotated(b.x.normalized(), deg_to_rad(float(_cfg.get("alpha", 20.0)))).normalized()
	if front:
		# toward the camera, tipped up over it: the source sits above and behind the camera's eye
		to_light = b.z.rotated(b.x.normalized(), -deg_to_rad(float(_cfg.get("alpha", 30.0)))).normalized()
		var radius := FRONT_FALLBACK_R
		if cam.has_method("eased_radius") and bool(cam.get("front_fill_distance")):
			radius = float(cam.call("eased_radius"))
		_update_front_for_radius(radius)
	if _lm_turn > 0.0 and not front:
		var lm := _landmark_bearing(cam)
		var flat := Vector3(to_light.x, 0.0, to_light.z)
		if lm != Vector3.ZERO and flat.length() > 0.001:
			var ang := flat.normalized().signed_angle_to(lm, Vector3.UP)
			to_light = to_light.rotated(Vector3.UP, clampf(ang, -deg_to_rad(_lm_turn), deg_to_rad(_lm_turn))).normalized()
	var up := Vector3.UP if absf(to_light.y) < 0.99 else Vector3.FORWARD
	global_transform = Transform3D(Basis.looking_at(-to_light, up), global_transform.origin)


func _mark_tree(n: Node) -> void:
	if n == null:
		return
	for g in n.find_children("*", "GeometryInstance3D", true, false):
		_mark(g)


# A ship's materials are set right after its mesh enters the scene, so the shared watcher (render/mesh_watch.gd) calls
# this at the end of the frame. A hull material set on a later frame reaches it through MeshWatch.touch (issue 1204).
func _mark(n) -> void:
	if not is_instance_valid(n) or not (n is GeometryInstance3D):
		return
	var g := n as GeometryInstance3D
	if DEAD.is_dead(g):
		_mark_dead(g)
		return
	if STAGE_IN.visible_layers(g) & (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER):
		return
	if _is_hull(g):
		if _has_mark(g, "look_rim_none"):   # issue 1315 and R545: Glasswright pearl takes neither rim
			return
		if _is_soft(g):      # issue 601: a stack-painted hull joins the soft rim light's layer instead
			STAGE_IN.add_visible_layer(g, LOOK.RIM_SOFT_LAYER)
			var sl = get_parent().get_node_or_null("LookRimSoft") if get_parent() else null
			if sl and not sl.get("_soft_seen"):
				sl.set("_soft_seen", true)
				sl.call("configure")
		else:
			STAGE_IN.add_visible_layer(g, LOOK.RIM_LAYER)
	elif front and _board_prop(g) and not (STAGE_IN.visible_layers(g) & LOOK.FRONT_LAYER):
		# issue 3062 (Neon blocker 8, Ryan's shot 8): station_T2's black pockets take the front fill, never the rims; so do
		# the board's derelict hulks and wreck pieces (Neon r1 blocker 1: they crushed to pure black under the grazing key)
		STAGE_IN.add_visible_layer(g, LOOK.FRONT_LAYER)


# Issue 4136: a wreck takes the front fill and never a rim light, whatever its material was copied from. This runs before
# the two early returns in _mark: a wreck already on a rim layer has to leave it, and Glasswright glass ("look_rim_none")
# used to miss the front fill too. The mesh watcher covers the whole tree, so a wreck in another world (the campaign map
# draws in its own, on its own layers) is left alone.
func _mark_dead(g: GeometryInstance3D) -> void:
	if g.is_inside_tree() and is_inside_tree() and g.get_world_3d() != get_world_3d():
		return
	var now := STAGE_IN.visible_layers(g)
	var want := (now & ~(LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER)) | LOOK.FRONT_LAYER
	if want == now:
		return
	if g.has_meta(STAGE_IN.META) and g.layers == STAGE_IN.BIT:
		g.set_meta(STAGE_IN.META, want)   # still waiting for its first draw: StageIn gives these layers back
	else:
		g.layers = want


# The metas that mark a solid board prop: station_T2, a hole's one station or hulk (blocker_visuals.gd one_piece), a hulk
# prop (a4_props.gd hulk), a stand-in derelict (hulk_fallback), a hole's wreck scatter, the debris field's wreck kit, a hulk
# hex's torn bits (board.gd _wreck_bits), a station's dock (blocker_visuals.gd station_dock) and an unwired hulk's
# fallback (blocker_visuals.gd, wreck_fallback_faction). The last three missed the front fill in Neon's r2 look.
const FRONT_PROP_METAS := ["station_T2", "hole_piece", "hulk_faction", "solid_derelict", "hole_debris", "wreck_piece",
	"wreck_bit", "station_dock", "wreck_fallback_faction"]


static func _board_prop(n: Node) -> bool:
	var p := n
	for i in 12:
		if p == null:
			return false
		for m in FRONT_PROP_METAS:
			if p.has_meta(m):
				return true
		p = p.get_parent()
	return false


static func _hull_mat(m: Material) -> bool:
	if m == null:
		return false
	if m.has_meta("look_hull"):
		return true
	if m.has_meta("fx_hull_source"):
		var src = m.get_meta("fx_hull_source")
		return src is Material and (src as Material).has_meta("look_hull")
	return false


static func _soft_mat(m: Material) -> bool:
	if m == null:
		return false
	if m.has_meta("look_rim_soft"):
		return true
	if m.has_meta("fx_hull_source"):
		var src = m.get_meta("fx_hull_source")
		return src is Material and (src as Material).has_meta("look_rim_soft")
	return false


static func _is_soft(g: GeometryInstance3D) -> bool:
	if _soft_mat(g.material_override):
		return true
	var mi := g as MeshInstance3D
	if mi == null or mi.mesh == null:
		return false
	for i in mi.mesh.get_surface_count():
		if _soft_mat(mi.get_active_material(i)):
			return true
	return false


static func _mark_mat(m: Material, key: String) -> bool:
	if m == null:
		return false
	if m.has_meta(key):
		return true
	if m.has_meta("fx_hull_source"):
		var src = m.get_meta("fx_hull_source")
		return src is Material and (src as Material).has_meta(key)
	return false


static func _has_mark(g: GeometryInstance3D, key: String) -> bool:
	if _mark_mat(g.material_override, key):
		return true
	var mi := g as MeshInstance3D
	if mi == null or mi.mesh == null:
		return false
	for i in mi.mesh.get_surface_count():
		if _mark_mat(mi.get_active_material(i), key):
			return true
	return false


static func _is_hull(g: GeometryInstance3D) -> bool:
	if _hull_mat(g.material_override):
		return true
	var mi := g as MeshInstance3D
	if mi == null or mi.mesh == null:
		return false
	for i in mi.mesh.get_surface_count():
		if _hull_mat(mi.get_active_material(i)):
			return true
	return false
