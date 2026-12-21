extends DirectionalLight3D
# Issue 3062 (Neon blocker 2, Dec 6): the dead-star board's shadow light. The Hollow Sun disc's omni cast a cube shadow
# over the whole board (about 0.6 units a texel, 15 times coarser than the key's cascades) and took a slot of the
# positional atlas that #3063's blast shadows share. This directional light carries most of the disc's light instead,
# aimed from the disc as seen on render/look.gd LANDMARK "ref_hexes" ring, with the key's own cascades. LOOK.landmark_rig
# sets it up on every board and hides it off dead-star boards. Each frame it copies the key's shadow reach, which
# battle.gd (and the look bench) set from the camera, so both shadow lights cover the same ground.

const LOOK := preload("res://render/look.gd")
const CamRig := preload("res://render/camera_rig.gd")

var key: DirectionalLight3D = null
var low := false


func _process(_dt: float) -> void:
	if not visible or not LOOK.ship_look_v2_enabled() or not is_instance_valid(key):
		return
	var reach := key.directional_shadow_max_distance
	if not is_equal_approx(directional_shadow_max_distance, reach):
		directional_shadow_max_distance = reach
	var cam := get_viewport().get_camera_3d() as CamRig if is_inside_tree() else null
	if cam != null:
		var radius: float = cam.eased_radius() if cam.has_method("eased_radius") else cam.r
		LOOK.apply_shadow_zoom(self, radius, low)
