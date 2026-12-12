extends SubViewportContainer
# The ledger shares the fleet renderer, including variant selection and resize framing.
const Portrait = preload("res://ui/campaign/fleet_portrait.gd")
var code := ""
var installed := false

func setup(C, ship: Dictionary) -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_PASS
	var art := Portrait.make(self, C, ship, Vector2i(640, 300), true)
	code = art["code"]
	installed = art["installed"]
