extends RefCounted
# Issue 2436, R492 (RULEBOOK 6.9a): every visible weapon layer piece is an authored Blender bake (a gas sim, a spray of
# curved threads, a mesh shell, a branching arc) packed into a flipbook under fx/atlases/weapons/<kind>/ by
# tools/blender/vfx/bake_weapons.py --recipe tools/blender/vfx/weapon_layers/<layer>.py and pack_weapons.py. The layers
# draw them only through this helper, which shades them exactly like today's weapon gas (fx_weapons._weapon_gas: the
# death flipbook shader, tinted by the colour the caller passes from faction_looks.json).
# A missing atlas is not silent: the piece is skipped, the kind is listed in fx.dstate["lw_missing"], and
# fx/test/weapon_layer_atlas_check.gd fails while any recipe kind has no packed atlas.

const FXW := preload("res://fx/fx_weapons.gd")
const SH := preload("res://fx/fx_shaders.gd")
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


# A baked piece that replaces a bright, short, flash-like picture (today's booked sprites): it goes through the same
# flash budget first (fx.flash_at with the piece's own centre, size, pixel floor and life, RULEBOOK 6.2), and when the
# booking is refused or Reduce Flashing is on it draws as a soft lift, as fx.spr does: strength min(3, s) * 0.4 and a
# life of at least 0.4 s. floor_kind is the sprite kind whose pixel floor the piece stands in for (SH.flash_sprite_floor);
# book_px, when set, is the pixel floor of the picture it replaces (px is the piece's own drawing floor).
static func draw_flash(fx, kind: String, p: Vector3, axis: Vector3, T: float, size: float, life: float, col: Color,
		strength: float, floor_kind: int, px := 0.0, src = null, gun := false, hero := false, book_px := -1.0) -> bool:
	# book the quad's own centre: draw() puts it size * 0.42 down the axis from p (fx_weapons._weapon_gas)
	var booked: bool = fx.flash_at(p + axis * size * 0.42, T, size, SH.flash_sprite_floor(floor_kind, px if book_px < 0.0 else book_px), life, gun, hero)
	if not booked:
		strength = minf(strength, 3.0) * 0.4
		life = maxf(life * 3.0, 0.4)
	draw(fx, kind, p, axis, T, size, life, col, strength, Vector3.ZERO, 1.0, 1.0, px, src)
	return booked


# A baked piece that rides its ship (Codex on PR 2461): a wound glow that outlives a recoil or a turn stays on the plate,
# as today's heat ring does (fx_weapons._heat_spot, parented to the ship's damage root). Its own quad, not a pooled
# picture (a pooled node must stay under fx), shaded exactly as fx_weapons._weapon_gas shades a piece. Skipped when the
# ship is dead or gone by the time it starts, like today's guard; freed with the ship if the ship goes first.
static func draw_attached(fx, kind: String, src, p: Vector3, axis: Vector3, T: float, size: float, life: float, col: Color,
		strength := 1.0, opacity := 1.0, directional := 1.0, px := 0.0) -> bool:
	if src == null or src.get("_dmg_root") == null:
		return draw(fx, kind, p, axis, T, size, life, col, strength, Vector3.ZERO, opacity, directional, px, src)
	if not has(kind):
		return draw(fx, kind, p, axis, T, size, life, col, strength, Vector3.ZERO, opacity, directional, px, src)
	var seed: float = fx.rng.randf()
	fx.record_spawn(src, p, true)
	# Artoo and Neon on PR 2461: take the hit point and axis into the ship's frame now, as today's heat ring does
	# (fx_weapons._heat_spot), so a ship that recoils or turns before the piece starts still gets it on the struck plate
	var root_xf: Transform3D = src._dmg_root.global_transform if src._dmg_root.is_inside_tree() else src.xf()
	var inv: Transform3D = root_xf.affine_inverse()
	var lp: Vector3 = inv * (p + axis * size * 0.42 * directional)
	var la: Vector3 = (inv.basis * axis).normalized()
	fx.later(T, func l_wgas_attached() -> void:
		if src.dead or src.gone or not is_instance_valid(src._dmg_root):
			return
		var now_axis: Vector3 = (src._dmg_root.global_transform.basis * la).normalized() if src._dmg_root.is_inside_tree() else axis
		var mi := MeshInstance3D.new()
		mi.name = "fx_weapon_" + kind
		mi.mesh = fx.pictures().quad
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = size * 3.0
		var m: ShaderMaterial = FXW._weapon_gas_material(fx, kind)
		m.set_shader_parameter("born", T)
		m.set_shader_parameter("lifetime", life)
		m.set_shader_parameter("extent", size * fx.unit)
		m.set_shader_parameter("intensity", strength)
		m.set_shader_parameter("plasma", 1.0)
		m.set_shader_parameter("hot", 1.0)
		m.set_shader_parameter("directional", directional)
		m.set_shader_parameter("tear_normal", now_axis)
		m.set_shader_parameter("velocity", Vector3.ZERO)
		m.set_shader_parameter("min_pixels", px)
		m.set_shader_parameter("weapon_tint", Vector3(col.r, col.g, col.b))
		m.set_shader_parameter("opacity", opacity)
		m.set_shader_parameter("spin", seed * TAU)
		mi.material_override = m
		src._dmg_root.add_child(mi)
		mi.position = lp
		var ref := weakref(mi)
		fx.later(T + life + 0.1, func l_wgas_attached_end() -> void:
			var node = ref.get_ref()
			if is_instance_valid(node):
				node.queue_free()
		)
	)
	return true
