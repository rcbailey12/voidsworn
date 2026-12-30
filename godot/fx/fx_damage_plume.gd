extends RefCounted
# Issue 2044: one anchored card composites a short core and a longer sheath from the shipped Mantaflow vent bake.
# No sprite stream, world-clock flicker, new bake or per-frame node allocation. The parent supplies the attachment pose.

const SH := preload("res://fx/fx_shaders.gd")
const ATLAS := "res://fx/atlases/death_vfx/damage_vent/damage_vent_"
const SCORCH_LIFE := 1.0
const LOOP_CURL := 0.14  # the loop shader's default curl (DAMAGE_PLUME loop_curl)
const LOOP_TIP := 0.87  # the loop shader's default tip fade start (DAMAGE_PLUME loop_tip)
const LOOP_TIP_END := 1.0  # the loop shader's default tip end (DAMAGE_PLUME loop_tip_end, issue 2908 run 8)
const CORE_LIFE := 0.20
const LOOK := preload("res://fx/faction_look.gd")
const HULK_DENSITY := 0.75
const HULK_WISP_DENSITY := 0.11
const HULK_SETTLE_S := 60.0
const GLASS_WOUND_PRISM := 0.78  # issue 4048: Glasswright wound vapour contour prism shimmer (DAMAGE_PLUME sheath_prism)
const GLASS_VAPOUR_PRISM := 0.56  # issue 4048: lighter Glasswright dent/vent/wisp vapour prism shimmer

enum Form { SCORCH, DENT, WOUND, VENT, WISP, WING, HULK }
enum Profile { BASE, ELECTRIC, VIOLET }


static func material(fx) -> ShaderMaterial:
	var m: ShaderMaterial = fx.mat(SH.DAMAGE_PLUME, 1, "#define COMPAT\n" if fx.compat else "", "damage plume")
	m.set_shader_parameter("colour_atlas", load(ATLAS + "color.png"))
	m.set_shader_parameter("heat_atlas", load(ATLAS + "thickness.png"))
	return m


# One baked gas volume, whether a hit washes over the plate, a joint vents,
# or a wreck leaks. Density and linear size share the same faction setting.
static func gas(faction: String) -> Color:
	return LOOK.scorch(faction)


static func gas_size(length: float, amount: float) -> float:
	return length * sqrt(amount)


static func set_gas(m: ShaderMaterial, faction: String, length: float, width: float,
		amount: float, density: float) -> void:
	var tint := gas(faction)
	var reach := gas_size(length, amount)
	var rgb := Vector3(tint.r, tint.g, tint.b)
	m.set_shader_parameter("colour_sheath", rgb)
	m.set_shader_parameter("split_wisp_tint", rgb)
	m.set_shader_parameter("dimensions", Vector2(reach * width, reach))
	m.set_shader_parameter("density", density * amount)


static func puff(fx, faction: String, p: Vector3, axis: Vector3, at: float, length: float,
		life: float, amount: float, velocity := Vector3.ZERO, density := 0.85, width := 0.9,
		heated := false, anchor: Node3D = null) -> MeshInstance3D:
	if amount <= 0.0 or length <= 0.0 or life <= 0.0 or not p.is_finite(): return null
	var plume: MeshInstance3D
	var attached := is_instance_valid(anchor) and anchor.is_inside_tree()
	# Issue 3063: away from the key shot a loose puff is one instance of the shared gas batch (one draw call for all of
	# them), and thins with the background under load. It returns null, as a skipped puff always has: callers that
	# restyle their card (split and Chorus mist puffs) are on dying ships, which stay key.
	var director = fx.get("director")
	if not attached and director != null and fx.get("gas_batch") != null and fx.gas_batch.ok and director.batch_gas(p):
		if director.keep("gas", p):
			fx.gas_batch.emit(faction, p, axis, at, length, life, amount, velocity, density, width, heated)
		return null
	if attached:
		plume = MeshInstance3D.new()
		plume.name = "fx_shared_gas"
		plume.mesh = fx.pictures().quad
		plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		plume.material_override = material(fx)
		anchor.add_child(plume)
		fx.later(at + life, fx.free_effect.bind(weakref(plume)))
	else:
		plume = fx.picture("shared_gas", material.bind(fx), "fx_shared_gas")
		fx.later(at + life, fx.free_picture.bind(weakref(plume), int(plume.get_meta("pic_gen"))))
	plume.set_meta("fx_picture_kind", "gas")
	plume.set_meta("gas_root", p)
	plume.global_position = p
	plume.extra_cull_margin = length * 2.0 + velocity.length() * life
	var m := plume.material_override as ShaderMaterial
	set_gas(m, faction, length, width, amount, density)
	m.set_shader_parameter("world_velocity", velocity)
	var direction := axis.normalized() if not axis.is_zero_approx() else Vector3.UP
	m.set_shader_parameter("axis_local", plume.global_basis.inverse() * direction if attached else direction)
	m.set_shader_parameter("phase", fposmod(p.dot(Vector3(0.13, 0.71, 0.29)), 1.0))
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("life_s", life)
	m.set_shader_parameter("core_power", 0.0)
	m.set_shader_parameter("heated_sheath", heated)
	# A pooled card may carry a split puff's wider curl and short tip (issue 2908 run 7, Artoo on PR 2979).
	m.set_shader_parameter("loop_curl", LOOP_CURL)
	m.set_shader_parameter("loop_tip", LOOP_TIP)
	m.set_shader_parameter("loop_tip_end", LOOP_TIP_END)
	m.set_shader_parameter("fade_in_s", 0.0)
	if heated:
		var glow := LOOK.core(faction)
		m.set_shader_parameter("colour_core", Vector3(glow.r, glow.g, glow.b))
	return plume


static func build(fx, parent: Node3D, p: Vector3, axis: Vector3, length: float, form: Form,
		fac: Dictionary, phase: float, name: String, tint := Color.TRANSPARENT,
		profile: Profile = Profile.BASE, faction := LOOK.FALLBACK) -> MeshInstance3D:
	var glow: Color = fac.damage_glow if tint == Color.TRANSPARENT else tint
	var substance: int = fac.wound_kind
	var width := 0.52
	var density := 0.75
	var power := 0.0
	var period := 1.8
	var life := 0.0
	var prism := 0.0
	match form:
		Form.SCORCH:
			density = 0.34
			life = SCORCH_LIFE
		Form.DENT:
			density = 0.66
		Form.WOUND:
			power = 1.35
		Form.VENT:
			width = 0.40
			density = 0.42
			period = 2.7
		Form.WISP:
			width = 0.35
			power = 0.42
		Form.WING:
			width = 0.28
			power = 0.65
			period = 1.25
		Form.HULK:
			width = 0.43
			period = 3.4
			density = HULK_DENSITY
	var sheath := LOOK.scorch_for(fac)
	match substance:
		1: # Living tissue vents organic mist and a low bioluminescent pulse, never metal fire.
			power *= 0.42
			if form == Form.WING: sheath = glow * 0.17
		2: # Clean pale vapour, with no soot or thermal core.
			# Issue 4048 (Ryan, Dec 16 2026: Glasswright damage looked cheap and unrelated to the ship): a thin, fine
			# sheath of translucent coolant and crystal vapour with a shimmering contour prism, never an opaque grey puff.
			# The hot core stays off (glass never burns); cold coolant carries stored light along its density contours.
			power = 0.0
			if form != Form.HULK:
				density *= 0.28
				width = maxf(width * 0.56, 0.34)
				sheath = glow * sheath
				prism = GLASS_WOUND_PRISM if form == Form.WOUND else GLASS_VAPOUR_PRISM
		3: # Ionisation takes the wound colour, never flame.
			if form == Form.WING: sheath = glow * 0.095
			else: power = 0.0
	match profile:
		Profile.ELECTRIC:
			# Wounds V2's cold electric vent (old sprite kind 26), with no thermal ramp or soot.
			power *= 0.38
			if form == Form.WING: sheath = glow * 0.18
		Profile.VIOLET:
			# The Eclipse wound lights its own buses, without a bright plume over the opening.
			power *= 0.35
	var m := material(fx)
	m.set_shader_parameter("colour_core", Vector3(glow.r, glow.g, glow.b))
	m.set_shader_parameter("colour_sheath", Vector3(sheath.r, sheath.g, sheath.b))
	m.set_shader_parameter("core_clip", CORE_LIFE)
	m.set_shader_parameter("core_power", power)
	m.set_shader_parameter("density", density)
	m.set_shader_parameter("dimensions", Vector2(length * width, length))
	if prism > 0.0:
		m.set_shader_parameter("sheath_prism", prism)
		m.set_shader_parameter("loop_curl", 0.065)
		m.set_shader_parameter("loop_tip", 0.48)
	if form == Form.HULK:
		var amount := LOOK.smoke(faction)
		set_gas(m, faction, length, width, amount, HULK_DENSITY)
		m.set_shader_parameter("core_power", 0.0)
		m.set_meta("smoke_amount", amount)
	m.set_shader_parameter("axis_local", axis.normalized() if axis.length_squared() > 0.0001 else Vector3.UP)
	m.set_shader_parameter("period", period)
	m.set_shader_parameter("phase", phase)
	m.set_shader_parameter("born", fx.now)
	m.set_shader_parameter("life_s", life)
	var plume := MeshInstance3D.new()
	plume.name = name
	# Issue 5133: share the picture pool unit quad geometry; each card keeps its own node and material_override.
	var quad: QuadMesh = null
	if fx != null and is_instance_valid(fx) and fx.has_method("pictures"):
		var pics = fx.pictures()
		if is_instance_valid(pics) or pics is Dictionary:
			var shared = pics.get("quad")
			if is_instance_valid(shared) and shared is QuadMesh:
				quad = shared as QuadMesh
	if quad == null:
		quad = QuadMesh.new()
		quad.size = Vector2.ONE
	plume.mesh = quad
	plume.material_override = m
	plume.position = p
	plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	plume.extra_cull_margin = length * 2.0
	parent.add_child(plume)
	if life > 0.0:
		fx.later(fx.now + life, _expire.bind(weakref(plume)))
	return plume


# R458: retire the density updates after a minute, but leave a thin vent attached until the wreck is cleared.
static func thin_hulk(m: ShaderMaterial, age: float) -> bool:
	var done := age >= HULK_SETTLE_S
	var density := HULK_WISP_DENSITY if done else lerpf(HULK_DENSITY, HULK_WISP_DENSITY, smoothstep(0.0, HULK_SETTLE_S, age))
	m.set_shader_parameter("density", density * float(m.get_meta("smoke_amount", 1.0)))
	return done


static func _expire(ref: WeakRef) -> void:
	var plume := ref.get_ref() as MeshInstance3D
	if is_instance_valid(plume):
		plume.queue_free()
