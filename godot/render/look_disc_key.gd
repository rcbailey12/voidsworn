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
	if visible and is_instance_valid(key):
		directional_shadow_max_distance = key.directional_shadow_max_distance
		var cam := get_viewport().get_camera_3d() as CamRig if is_inside_tree() else null
		if cam != null:
			LOOK.apply_shadow_zoom(self, cam.r, low)
