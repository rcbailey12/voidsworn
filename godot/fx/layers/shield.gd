# Issue 2436, the shield layer of the layered weapon effects. Loaded only when VS_LAYER_SPLIT names "shield" or "all"
# (fx/fx_layers.gd); with the switch off nothing here is parsed and the game is today's.
#
# A heavy round on a shield (torpedo and rockets, macro shell, gauss slug, and every other kinetic or torpedo look that
# takes fx_weapons._shield_impact's shell branch; beams, ion, las and flak keep today's path):
#  1. Ripple. The shield shader's hits array alone (issue 4149 retired the floating ripple picture that lay over it),
#     retuned per weapon: the torpedo the biggest and slowest body, the macro shell a heavier punch than a light gun, the
#     gauss slug a tight, fast, hard ring.
#  2. Crackle (R492, RULEBOOK 6.9a): one baked branching-arc flipbook (tools/blender/vfx/weapon_layers/shield.py) drawn
#     through fx/layers/book.gd at the contact, a little outside the skin, its +Y on the shield normal, so the arms run
#     out along the skin from the contact and curl back as the bubble falls away. Torpedo and rockets: the big, slow tree
#     (lw_shield_arc_torp); macro and every other round: lw_shield_arc_shell; gauss: a tight, fast one
#     (lw_shield_arc_gauss) leaning along the slug's travel. The star fans out its own glass arc. The hot root is the flare: it rides today's
#     booking (flash_at with the arc's own centre, size and life and today's pixel floor), soft when refused
#     or under Reduce Flashing. Tinted with the contact colour from faction_looks.json (crisp white on the Directorate).
#     Sized by the weight stand-in (R493) and kept inside the ripple's own cap on the bubble.
# Cost per shot against today: no extra light, raycast or flash booking; one baked picture in place of the flare sprite
# and today's 3 to 8 ribbons; no shader change. A shield hit makes no smoke (R271); a breaking hit keeps today's sparks,
# dust and shake.
extends RefCounted

const FXW := preload("res://fx/fx_weapons.gd")
const SH := preload("res://fx/fx_shaders.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const BOOK := preload("res://fx/layers/book.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")

const FLAK := ["flak", "pflak", "gflak", "gsentry", "mflak", "spores", "guns"]
# per look: ripple strength, spread (world, times k), life; the arc piece, its reach (share of the spread), its life,
# how far it leans along the shot (gauss)
const TORP := {"s": 2.2, "spread": 26.0, "life": 1.15, "kind": "lw_shield_arc_torp", "reach": 0.70, "alife": 0.78, "lean": 0.0, "lit": 0.606}
const STAR := {"kind": "lw_shield_arc_star", "lit": 0.553}
const SHELL := {"s": 1.4, "spread": 16.0, "life": 0.66, "kind": "lw_shield_arc_shell", "reach": 0.58, "alife": 0.60, "lean": 0.0, "lit": 0.462}
const GAUSS := {"s": 1.8, "spread": 9.0, "life": 0.45, "kind": "lw_shield_arc_gauss", "reach": 0.95, "alife": 0.62, "lean": 0.55, "lit": 0.251}
# "lit": the bake's widest lit extent as a share of its cell, measured on the committed atlas at full resolution: every
# texel with any alpha, in any frame, reaching one texel further for linear filtering, with the directional quad's 0.6
# width (Codex on PR 2461; weapon_layer_atlas_check holds these to the atlases). The drawn quad is
# 1.45 times its size (fx_weapons._weapon_shader), so at the pixel floor the lit tree is lit * 1.45 of the floor.
const QUAD_GROW := 1.45
# the baked tree's farthest tip sits at this share of the drawn quad's size (shield.py: 1.75 of the 2.0 half tile, and
# the weapon gas quad is 1.45 times its size)
const TREE_SHARE := 0.63
const ARC_K := 0.5      # arc reach against the wave 1 spread (run 2 look)
const LIFT := 0.15     # how far outside the skin the arc is drawn, times k (the flare's old centre)


# The hits this layer draws: every round or torpedo, not beams (their dwell rings stay today's), not ion, las or flak.
static func owns(lk: String, torp: bool, beam: bool, light: bool) -> bool:
	return not beam and not light and lk != "ion" and not (lk in FLAK)


static func impact(fx, lk: String, w: int, Tg, tg: Dictionary, T: float, dir: Vector3, k: float, torp: bool, light: bool,
		fraction: float, hero_torp: bool) -> void:
	var p: Vector3 = tg["p"]
	var n: Vector3 = tg["n"]
	var core: Color = FXW._shield_contact_color(Tg)
	var spec: Dictionary = TORP if torp else (GAUSS if lk == "gauss" else SHELL)
	if lk == "star" and BOOK.has(STAR["kind"]):
		spec = spec.merged(STAR, true)
	var strength: float = float(spec["s"])
	if not torp and lk != "gauss" and w <= 2:
		strength = 1.0
	strength *= 1.3
	var rung: float = FXW.ORDNANCE_RUNGS.get(lk, 1.0)
	var spread: float = float(spec["spread"]) * k * (0.76 if torp else 1.0) * rung
	var life: float = float(spec["life"])
	var breaking := bool(tg.get("breaking", false))
	if FXW._surface_hull_present(Tg):
		Tg.shield_hit(fx, tg["local"], T, strength, spread, life, fraction)
	# The ladder sizes, as today.
	var gt: float = float(tg.get("gk", 1.0)) * float(tg.get("tk", 1.0))
	var spx: float = 46.0 if w <= 2 else 56.0
	var rpx: float = spx * 1.3
	if torp:
		spx = float(FXW.LADDER_PX["torp_shield"]) * gt * rung * 0.62
		rpx = float(FXW.LADDER_PX["torp_ripple"]) * gt * rung * 0.76
	var booked := _crackle(fx, lk, w, Tg, p, n, T, dir, k, spec, spread, core, spx, torp, hero_torp, breaking, _hit_of(tg))
	FXW._note(fx, "flash", "shield", Vector3.ZERO, n, 0.30, spx)
	FXW._note(fx, "ripple", "shield", Vector3.ZERO, n, 0.9, rpx)
	# The failure path uses authored Blender flipbooks (RULEBOOK 6.9a, issue 3323): no code sparks or distortion.
	if breaking:
		break_sparks(fx, p, n, T, k, FXW._spark_faction(Tg), 16 if torp else 10, torp, core)
		if torp:
			break_shock(fx, p, n, T, k, core, 3.8 * k, 0.28, false, Tg)
			fx.shake(T, 0.12, p)
	if torp and FXW.ORDNANCE_RUNGS.has(lk):
		fx.light(p, T, FXW.ORDNANCE_LIGHT.hit_life, FXW.ORDNANCE_LIGHT.shield * rung, core, 0,
			FXW.ORDNANCE_LIGHT.short_reach, hero_torp and booked)
	else: # Rams use the torpedo ripple but keep their own light.
		fx.light(p if torp else p + n * 2.0 * k, T, 0.12 if torp else 0.3,
			1.35 if torp else FXW.HULL_LIGHT, core, 0, FXW.TORP_LIGHT_REACH if torp else 0.0, hero_torp and booked)


# Additive emissive shader for shield flashes, break rings, hex tiles, and shield threads (issue 3323 run 2):
# avoids blend_mix smoke discs, keeps saturated faction tint without neutral white bleaching, draws at exact extent,
# and supports conformal shield-surface orientation/curvature (surface_mode > 0.5) with zero extra shaders.
static func emissive_shader_code(weapon_code: String, compat := false) -> String:
	var code: String = weapon_code
	code = SH.patch(code, "render_mode unshaded,", "render_mode unshaded, blend_add,")
	code = SH.patch(code, "uniform float intensity = 1.0;",
		"uniform float intensity = 1.0;\nuniform float surface_mode = 0.0;\nuniform vec2 dome_curve = vec2(0.0);\nuniform float max_extent = 0.0;")
	code = SH.patch(code, "float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX)) * 1.45;",
		"float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX));")
	code = SH.patch(code, "POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(offset, 0.0), 1.0);", """if (surface_mode > 0.5) {
		float s_sz = max_extent > 0.001 ? min(size, max_extent) : size;
		vec2 lxy = vec2(VERTEX.x, VERTEX.y) * s_sz;
		float sag = clamp(0.5 * (lxy.x * lxy.x * dome_curve.x + lxy.y * lxy.y * dome_curve.y), s_sz * -0.45, s_sz * 0.45);
		vec3 wp = (MODEL_MATRIX * vec4(lxy.x, lxy.y, -sag, 1.0)).xyz + velocity * elapsed;
		vec3 vw = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
		particle_depth = -vw.z;
		POSITION = PROJECTION_MATRIX * vec4(vw, 1.0);
	} else {
		POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(offset, 0.0), 1.0);
	}""")
	code = SH.patch(code, "vec2 uv = atlas_rect.xy + vec2(UV.x, mix(UV.y, 1.0 - UV.y, directional)) * atlas_rect.zw;", """vec2 base_uv = UV;
	float in_uv = 1.0;
	if (surface_mode > 0.5) {
		float cs = cos(spin);
		float sn = sin(spin);
		vec2 uc = UV - vec2(0.5);
		base_uv = vec2(uc.x * cs - uc.y * sn, uc.x * sn + uc.y * cs) + vec2(0.5);
		in_uv = 1.0 - smoothstep(0.43, 0.5, length(uc));   // a round edge: no square corner ever shows on the skin
	}
	vec2 uv = atlas_rect.xy + vec2(base_uv.x, mix(base_uv.y, 1.0 - base_uv.y, directional)) * atlas_rect.zw;""")
	code = SH.patch(code, "vec3 core = mix(weapon_tint, vec3(0.9), age * 0.45);",
		"vec3 core = mix(weapon_tint, weapon_tint * 0.78 + vec3(0.22), (1.0 - age) * 0.25);")
	code = SH.patch(code, "ALBEDO = smoke * (1.0 - plasma) * power * fx_gain;", "ALBEDO = vec3(0.0);")
	code = SH.patch(code, "ALBEDO += core * (0.9 + gas.r * 1.6) * pulse * power * fx_gain;",
		"ALBEDO += core * (0.45 + gas.r * 1.35) * (1.0 - smoothstep(0.10, 0.95, age)) * power * fx_gain;")
	code = SH.patch(code, "ALPHA *= mix(fac_smoke, 1.0, keep);",
		"ALBEDO *= clamp(ALPHA * in_uv, 0.0, 1.0); ALPHA = 1.0;")
	return ("#define COMPAT\n" if compat else "") + code


static func _emissive_shader(fx) -> Shader:
	if not fx.dstate.has("shield_emissive_shader"):
		FXW._weapon_shader(fx)
		var full_code := emissive_shader_code(fx.dstate["weapon_flipbook_code"], fx.compat)
		fx.dstate["shield_emissive_shader"] = SKEEP.of(full_code)
	return fx.dstate["shield_emissive_shader"]


static func _emissive_material(fx, kind: String) -> ShaderMaterial:
	var m: ShaderMaterial = FXW._weapon_gas_material(fx, kind)
	m.shader = _emissive_shader(fx)
	return m


# One additive emissive Blender flipbook piece for shield flashes, shatter rings, hex tiles, and shield threads.
static func draw_emissive(fx, kind: String, p: Vector3, axis: Vector3, T: float, size: float, life: float, col: Color,
		strength := 1.0, velocity := Vector3.ZERO, opacity := 1.0, directional := 1.0, px := 0.0, src = null, flash := -1.0,
		surface_conformal := false) -> bool:
	if not BOOK.has(kind):
		return BOOK.draw(fx, kind, p, axis, T, size, life, col, strength, velocity, opacity, directional, px, src, flash)
	var seed: float = fx.rng.randf()
	var sframe: Dictionary = COMBAT_VFX.shield_surface_frame(src, p, axis) if surface_conformal else {}
	fx.record_spawn(src, p, true)
	fx.later(T, func l_sgas() -> void:
		var mi: MeshInstance3D = fx.picture("wgas_add|" + kind, func() -> ShaderMaterial: return _emissive_material(fx, kind), "fx_weapon_" + kind)
		mi.extra_cull_margin = size * 3.0 + velocity.length() * life
		var m := mi.material_override as ShaderMaterial
		m.set_shader_parameter("born", T)
		m.set_shader_parameter("lifetime", life)
		var eff_size: float = size * fx.unit
		if surface_conformal and float(sframe.get("max_extent", 0.0)) > 0.001:
			eff_size = minf(eff_size, float(sframe["max_extent"]))
		m.set_shader_parameter("extent", eff_size)
		m.set_shader_parameter("intensity", strength)
		m.set_shader_parameter("plasma", 1.0)
		m.set_shader_parameter("hot", 1.0)
		m.set_shader_parameter("directional", 0.0 if surface_conformal else directional)
		m.set_shader_parameter("root_shift", FXW.card_shift(kind))   # this pool clears it on every return
		m.set_shader_parameter("tear_normal", axis)
		m.set_shader_parameter("velocity", velocity)
		m.set_shader_parameter("min_pixels", px)
		m.set_shader_parameter("weapon_tint", Vector3(col.r, col.g, col.b))
		m.set_shader_parameter("opacity", opacity)
		m.set_shader_parameter("spin", seed * TAU)
		m.set_shader_parameter("soft_flash", maxf(flash, 0.0))
		m.set_shader_parameter("calm_intensity", FXW.SOFT_FLASH_POWER if flash >= 0.0 else 0.0)
		m.set_shader_parameter("fade_soft_opacity", flash >= 0.0)
		m.set_shader_parameter("surface_mode", 1.0 if surface_conformal else 0.0)
		m.set_shader_parameter("dome_curve", sframe.get("curve", Vector2.ZERO) if surface_conformal else Vector2.ZERO)
		m.set_shader_parameter("max_extent", float(sframe.get("max_extent", 0.0)) if surface_conformal else 0.0)
		if surface_conformal:
			mi.mesh = COMBAT_VFX.surface_patch_mesh(fx)
			var live_frame := sframe
			if bool(sframe.get("has_target", false)) and src != null and not src.gone and is_instance_valid(src.root):
				var xf: Transform3D = src.xf()
				var wn: Vector3 = (xf.basis * (sframe["ln"] as Vector3)).normalized()
				var wt1: Vector3 = (xf.basis * (sframe["lt1"] as Vector3)).normalized()
				var wt2: Vector3 = wn.cross(wt1).normalized()
				wt1 = wt2.cross(wn).normalized()
				live_frame = sframe.duplicate()
				live_frame["normal"] = wn
				live_frame["basis"] = Basis(wt1, wt2, wn)
				live_frame["pos"] = xf * (sframe["lp"] as Vector3) + wn * 0.025
			mi.global_transform = Transform3D(live_frame["basis"], live_frame["pos"])
			mi.set_meta("shield_surface_aligned", true)
			mi.set_meta("shield_surface_normal", live_frame["normal"])
			mi.set_meta("shield_surface_pos", live_frame["pos"])
			COMBAT_VFX.register_surface_follower(fx, mi, src, live_frame, T + life + 0.1)
		else:
			mi.global_position = p
		fx.later(T + life + 0.1, fx.free_picture.bind(weakref(mi), int(mi.get_meta("pic_gen"))))
	)
	return true


# Authored Blender flipbook burst for breaking shield impacts and collapse knots (RULEBOOK 6.9a, issue 3323).
static func break_sparks(fx, p: Vector3, n: Vector3, T: float, k: float, faction: String, count: int, torp: bool,
		fallback_col: Color) -> void:
	var tint: Color = fx.spark_colour(faction, fx.SparkRole.SHIELD)
	if tint.a <= 0.0:
		tint = fallback_col
	var glass := faction == "glasswrights"
	var kind := "lw_impact_glints" if glass else ("lw_impact_threads_torp" if torp else "lw_impact_threads_macro")
	var sprays := 1 if fx.quality == "low" else (2 if torp or count >= 12 else 1)
	var life := 0.46 if glass else (0.42 if torp else 0.34)
	var size := (3.2 if torp else 2.2) * k
	var power := (1.5 if glass else 1.7) * (0.65 if fx.reduce_flashing else 1.0)
	var t1 := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	var t2 := n.cross(t1)
	for j in sprays:
		var axis := n if j == 0 else (n + (t1 if j % 2 == 1 else t2) * 0.45).normalized()
		draw_emissive(fx, kind, p + n * 0.03 * k, axis, T + 0.02 * j, size * (1.0 - 0.12 * j), life, tint, power,
			Vector3.ZERO, 1.0, 1.0, 4.0)
	FXW._note(fx, "spark", "shield", n * 6.0 * k, n, life)


# Authored Blender radial shatter ring replacing legacy shield distortion and straight-line knot sparks.
# Set include_shatter=false on the initial breaking-torpedo impact cue so the collapse knot (fx_ship.gd)
# remains the single canonical owner of COMBAT_VFX.shield_break().
static func break_shock(fx, p: Vector3, n: Vector3, T: float, k: float, col: Color, size := 3.0, life := 0.24,
		include_shatter := true, target = null) -> void:
	var power := 1.45 * (0.6 if fx.reduce_flashing else 1.0)
	draw_emissive(fx, "lw_shield_break_ring", p, n, T, size, life, col, power, Vector3.ZERO, 0.9, 0.0, 5.0, target, -1.0, true)
	if include_shatter:
		COMBAT_VFX.shield_break(fx, p, n, T, k, col, size, maxf(life, 0.52), target)


# Meridian's alternate breaks release one lattice burst at contact. Collapse
# already releases it at the closing knot through break_shock.
static func lattice_break(fx, p: Vector3, n: Vector3, at: float, k: float, col: Color) -> void:
	COMBAT_VFX.shield_break(fx, p, n, at, k, col.lerp(Color.WHITE, 0.35), 2.8 * k, 0.65)


# Today's contact booking (the same centre, size, pixel floor and refusals as fx_weapons._shield_crackle), drawn as the
# baked branching arc instead of the flare sprite and ribbons. Returns whether the flash was granted.
static func _crackle(fx, lk: String, w: int, Tg, p: Vector3, n: Vector3, T: float, dir: Vector3, k: float,
		spec: Dictionary, spread: float, col: Color, px: float, torp: bool, hero: bool, breaking: bool, hd: Dictionary) -> bool:
	var centre := p + n * LIFT * k
	# reach over the skin: the spread's share, never past the ripple's own cap on this bubble (the SHIELD shader holds a
	# ripple inside 0.72 of the shield's radius)
	# run 2 PC clips: the arcs ran off the bubble into space (sheets_run2/LW2_lw_torp_shield_close__c26); ARC_K holds
	# them on the skin around the contact
	var reach: float = spread * float(spec["reach"]) * (0.85 if lk == "rockets" else 1.0) * ARC_K
	if Tg != null and Tg.get("hull") != null and Tg.hull.has_method("shield_radii"):
		var rad: Vector3 = Tg.hull.shield_radii()
		reach = minf(reach, rad.length() * 0.45 * float(spec["reach"]))
	var size: float = reach / TREE_SHARE * BOOK.size(fx, hd)
	# One footprint for draw and booking (Codex on PR 2461): the arc is this hit's shield row picture. The row (px) carries
	# the gun and the target; this hit's severity against a solid hit of the same gun scales it, so a graze and a heavy hit
	# differ at every camera. The world size never draws wider than that row (hit_recipe_check 10), the drawn pixel floor
	# is the row over the tree's share of its quad, and the counter books the same row.
	var row_px: float = px * BOOK.size(fx, hd) / BOOK.size(fx)
	size = BOOK.fit_row(fx, centre, size, 13, row_px)
	# +Y of the bake on the normal; the gauss tree leans along the slug's travel over the skin
	var axis := n
	var lean: float = float(spec["lean"])
	if lean > 0.0 and dir != Vector3.ZERO:
		var along := dir - n * dir.dot(n)
		if along.length() > 0.01:
			axis = (n + along.normalized() * lean).normalized()
	# Issue 3130: shade shield crackle arcs through the additive emissive shader instead of blend_mix smoke wash,
	# keeping the shield hex/ripple pattern and forked arcs sharp without a flat white contact disc while honoring
	# exact RULEBOOK 6.2 flash booking (same centre, footprint, pixel floor and calm softening).
	var row_floor: float = SH.flash_sprite_floor(13, row_px)
	var booked: bool = fx.flash_at(centre, T, size / FXW.BURST_PX_K, row_floor, float(spec["alife"]), not torp, hero)
	var strength: float = 0.72 if torp else 1.15
	var life: float = float(spec["alife"])
	if not booked:
		strength = FXW.FLASH_LIFT_POWER if fx.flash_lift else minf(strength, FXW.SOFT_FLASH_POWER)
		life = maxf(life, 1.2 if fx.flash_lift else 0.4)
	var soft: bool = not booked or fx.reduce_flashing
	draw_emissive(fx, String(spec["kind"]), centre, axis, T, size, life, col, strength, Vector3.ZERO, 1.0, 1.0,
		floor_px(spec, row_px), Tg, 1.0 if soft else 0.0)
	return booked


# The drawing pixel floor whose lit tree fits the booked row on screen. The counter books whole pixels
# (SH.flash_sprite_floor rounds the row down) and the drawn quad can round up by one, so the floor keeps a pixel back.
static func floor_px(spec: Dictionary, row_px: float) -> float:
	return maxf(floorf(row_px) - 1.0, 0.0) / (QUAD_GROW * float(spec["lit"]))


# The real hit result (shield, hull, crit, killed) that fx_weapons._impact hands over in tg["hd"] when this layer is on,
# so the arc's size follows the same severity (graze, solid, heavy, kill) as the sound (R493, Astra on PR 2472). A caller
# with no hit (the shield_flash_booking fixture) gets a plain solid shield hit.
static func _hit_of(tg: Dictionary) -> Dictionary:
	var hd = tg.get("hd")
	return hd if hd is Dictionary else {"shield": 1.0}
