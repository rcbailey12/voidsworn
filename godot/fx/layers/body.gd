# Wave 2 (2822): the star's etched crystal and glints loop together. Torpedoes and rockets keep their kit casings.
extends RefCounted

const BOOK := preload("res://fx/layers/book.gd")
const FXW := preload("res://fx/fx_weapons.gd")
const LOOK := preload("res://fx/faction_look.gd")

const STAR := ["lw_body_core_star", "lw_body_glints_star"]
const CARD_PX := 34.0 # the occupied part of the cell is about 11 px wide at the battle camera


# Build with the pooled round. The invisible solid sphere still gives the star its original contact bounds.
static func build_star(fx, node: Node3D) -> bool:
	for kind in STAR:
		if not BOOK.has(kind):
			return false
	var pieces: Array[MeshInstance3D] = []
	for i in STAR.size():
		pieces.append(card(fx, node, STAR[i], i, Vector2(0.84, 1.45) if i == 0 else Vector2(0.92, 1.25),
			1.0 if i == 0 else 0.66))
	node.set_meta("baked_body", pieces)
	return true


static func arm_star(fx, shot: Dictionary, node: Node3D) -> void:
	for piece: MeshInstance3D in node.get_meta("baked_body"):
		arm_card(fx, piece, shot, float(shot["lt"]))


static func card(fx, node: Node3D, kind: String, layer: int, shape: Vector2, opacity: float) -> MeshInstance3D:
	var piece := MeshInstance3D.new()
	piece.name = "fx_weapon_" + kind
	piece.mesh = fx.pictures().quad
	piece.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat: ShaderMaterial = FXW._weapon_gas_material(fx, kind)
	mat.shader = FXW._weapon_body_shader(fx)
	mat.set_shader_parameter("star_piece", float(layer))
	var seam: Color = LOOK.of("glasswrights")["star_seam_glass"]
	mat.set_shader_parameter("seam_glass", Vector3(seam.r, seam.g, seam.b))
	mat.set_shader_parameter("min_pixels", CARD_PX)
	mat.set_shader_parameter("pic_shape", shape)
	mat.set_shader_parameter("opacity", opacity)
	piece.material_override = mat
	node.add_child(piece)
	return piece


static func arm_card(fx, piece: MeshInstance3D, shot: Dictionary, born: float) -> void:
	var extent: float = BOOK.flight_size(fx, shot) * fx.unit
	var tint: Color = shot["fac"]["engine"] # use the palette, never the shot's amplified drive power
	var mat := piece.material_override as ShaderMaterial
	mat.set_shader_parameter("born", born)
	mat.set_shader_parameter("extent", extent)
	mat.set_shader_parameter("weapon_tint", Vector3(tint.r, tint.g, tint.b))
	piece.extra_cull_margin = extent * 2.0
