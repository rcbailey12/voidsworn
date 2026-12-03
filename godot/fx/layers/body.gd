# Wave 2 (2822): the star is a paired looping flipbook. Torpedoes and rockets keep their authored kit casings.
extends RefCounted

const BOOK := preload("res://fx/layers/book.gd")
const FXW := preload("res://fx/fx_weapons.gd")

const STAR := ["lw_body_core_star", "lw_body_glints_star"]


# Build with the pooled round. The invisible solid sphere still gives the star its original contact bounds.
static func build_star(fx, node: Node3D) -> bool:
	for kind in STAR:
		if not BOOK.has(kind):
			return false
	var pieces: Array[MeshInstance3D] = []
	for kind in STAR:
		var piece := MeshInstance3D.new()
		piece.name = "fx_weapon_" + kind
		piece.mesh = fx.pictures().quad
		piece.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat: ShaderMaterial = FXW._weapon_gas_material(fx, kind)
		mat.shader = FXW._weapon_body_shader(fx)
		mat.set_shader_parameter("plasma", 1.0)
		mat.set_shader_parameter("intensity", 1.0)
		piece.material_override = mat
		node.add_child(piece)
		pieces.append(piece)
	node.set_meta("baked_body", pieces)
	return true


static func arm_star(fx, shot: Dictionary, node: Node3D) -> void:
	var extent: float = BOOK.flight_size(fx, shot) * fx.unit
	var tint: Color = shot["col"]
	for piece: MeshInstance3D in node.get_meta("baked_body"):
		var mat := piece.material_override as ShaderMaterial
		mat.set_shader_parameter("born", shot["lt"])
		mat.set_shader_parameter("extent", extent)
		mat.set_shader_parameter("weapon_tint", Vector3(tint.r, tint.g, tint.b))
		piece.extra_cull_margin = extent * 2.0
