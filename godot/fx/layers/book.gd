extends RefCounted
# Issue 2436, R492 (RULEBOOK 6.9a): every visible weapon layer piece is an authored Blender bake (a gas sim, a spray of
# curved threads, a mesh shell, a branching arc) packed into a flipbook under fx/atlases/weapons/<kind>/ by
# tools/blender/vfx/bake_weapons.py --recipe tools/blender/vfx/weapon_layers/<layer>.py and pack_weapons.py. The layers
# draw them only through this helper, which shades them exactly like today's weapon gas (fx_weapons._weapon_gas: the
# death flipbook shader, tinted by the colour the caller passes from faction_looks.json).
# A missing atlas is not silent: the piece is skipped, the kind is listed in fx.dstate["lw_missing"], and
# fx/test/weapon_layer_atlas_check.gd fails while any recipe kind has no packed atlas.

const FXW := preload("res://fx/fx_weapons.gd")
const DIR := "res://fx/atlases/weapons/"


static func has(kind: String) -> bool:
	return ResourceLoader.exists(DIR + kind + "/" + kind + "_color.png")


# One baked piece. axis: +Y of the bake (the shot axis or the surface normal). size in battle units before fx.unit.
static func draw(fx, kind: String, p: Vector3, axis: Vector3, T: float, size: float, life: float, col: Color,
		strength := 1.0, velocity := Vector3.ZERO, opacity := 1.0, directional := 1.0, px := 0.0, src = null) -> bool:
	if not has(kind):
		var miss: Dictionary = fx.dstate.get("lw_missing", {})
		if not miss.has(kind):
			push_warning("weapon layer atlas missing: " + kind)
		miss[kind] = int(miss.get(kind, 0)) + 1
		fx.dstate["lw_missing"] = miss
		return false
	FXW._weapon_gas(fx, p, axis, T, size, kind, life, col, strength, velocity, opacity, directional, px, src)
	return true
