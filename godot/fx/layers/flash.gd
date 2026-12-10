# Issue 2419 / Issue 3303 (RULEBOOK 6.9a, R492): the FLASH layer and authored contact pops.
#
# The first white light of a big death core, a cook-off (chain) blast and a heavy hit, judged up close (camera 26):
#  1. Tight card. The baked flash card is sized in pixels at the battle camera (extent = px at 170) with the same pixel
#     floor (min_pixels). Up close the world extent won, so the card grew into a white cloud over a third of the hull.
#     Here the world extent is cut to CLOSE_SHARE; the pixel floor is untouched, so at the battle camera the card is
#     the size it was, and near the ship it is a compact burst on the plating.
#  2. Pinpoint. An authored Blender flash flipbook (lw_flash_sunward_heavy_hit) sits on the plate for the first tenth of
#     a second, replacing the untextured SPR_DEATH_CORE (kind 24, 56 px floor) sprite.
#  3. Hull kiss. A short, tight light just off the plate puts a hot spot on the hull round the flash. Its peak stays
#     under fx.FLASH_LIGHT, so it never counts as a flash; a refused flash or Reduce Flashing gets none.
#  4. Contact pops (contact_pop): replaces untextured SH.SPRITE kind 0 / kind 13 contact pops on hits and deaths with
#     the authored Blender lw_muzzle_pop flipbook, both when VS_LAYER_SPLIT is unset and =all.
extends RefCounted

const PILOT := preload("res://fx/layers/pilot.gd")
const BOOK := preload("res://fx/layers/book.gd")
const SH := preload("res://fx/fx_shaders.gd")

const CLOSE_SHARE := 0.42     # share of the battle-camera world extent the card keeps (the pixel floor keeps 170)
const PIN_LIFE := 0.11        # seconds: inside the 0.25 s full-heat cap with room to spare
const PIN_I := 4.2            # authored flash intensity (calibrated for lw_flash_sunward_heavy_hit)
const PIN_SHARE := 0.34       # the pinpoint's size as a share of the drawn card up close
const PIN_WHITE := 0.82       # how far the pinpoint's tint is pulled to white
const KISS_PEAK := 4.5        # parked well under fx.FLASH_LIGHT (8.0)
const PIN_FLOOR := 0.12       # pinpoint's pixel floor as a share of the parent card's (no 56 px kind-24 floor)
const KISS_LIFE := 0.16
const KISS_LIFT := 0.06       # share of the card's world extent the kiss light sits off the plate
const KISS_REACH := 0.55      # ... and how far it carries, as a share of that extent


static func _white(c: Color, k: float) -> Color:
	return Color(c.r, c.g, c.b).lerp(Color(1, 1, 1), k)


static func _to_cam(fx, p: Vector3) -> Vector3:
	if fx.camera == null or not is_instance_valid(fx.camera):
		return Vector3.UP
	var d: Vector3 = fx.camera.global_position - p
	return d.normalized() if d.length() > 1e-3 else Vector3.UP


static func _cam_dist(fx, p: Vector3) -> float:
	if fx.camera == null or not is_instance_valid(fx.camera):
		return INF
	return fx.camera.global_position.distance_to(p) / maxf(fx.unit, 1e-4)


static func _toward(fx, p: Vector3, d: float) -> Vector3:
	var dist: float = _cam_dist(fx, p) * maxf(fx.unit, 1e-4)
	return p + _to_cam(fx, p) * minf(d, dist * 0.25)


static func _dress(fx, mat: ShaderMaterial, p: Vector3, n: Vector3, extent: float, divisor: float, px: float, t: float,
		col: Color, bright: bool, vel := Vector3.ZERO, surface := false) -> void:
	if mat != null:
		mat.set_shader_parameter("extent", extent * CLOSE_SHARE)
	if fx.quality == "low" or not p.is_finite():
		return
	var drawn: float = extent * CLOSE_SHARE / maxf(divisor, 0.5)   # the card's world size up close
	var u: float = maxf(fx.unit, 1e-4)
	var on_plate: Vector3 = p + n * drawn * KISS_LIFT
	if bright and not fx.reduce_flashing:
		# Authored Blender flash pinpoint (lw_flash_sunward_heavy_hit), never untextured SPRITE kind 24.
		var pin := p if surface else _toward(fx, on_plate, drawn * 0.7)
		var pin_w := drawn * PIN_SHARE
		var pin_px := maxf(px * PIN_FLOOR, 1.0)
		var pic := PILOT.draw(fx, PILOT.HIT, "flash", pin, n, t, pin_w, PIN_LIFE,
			PIN_I, pin_px, false, null, null, vel, null, true, false)
		if pic != null:
			var pm := pic.material_override as ShaderMaterial
			PILOT.set_impact_cells(pm, false)
			pm.set_shader_parameter("metal_mote_tint", _white(col, PIN_WHITE))
			pm.set_shader_parameter("ordnance_contact", true)
	# A refused or calm flash gets no kiss: its own light already gives the soft lift.
	if bright and not fx.reduce_flashing:
		var light := p if surface else _toward(fx, on_plate, drawn * 0.2)
		fx.light(light, t, KISS_LIFE, KISS_PEAK, _white(col, 0.55), 0,
			maxf(drawn * KISS_REACH / u, 3.0))


# Authored Blender contact pop (lw_muzzle_pop) replacing untextured SH.SPRITE kind 0 / kind 13 pops on hits and deaths.
static func contact_pop(fx, p: Vector3, n: Vector3, t: float, life: float, col: Color, power: float, size: float,
		px := 0.0, src = null, book := false, vel := Vector3.ZERO) -> void:
	if not p.is_finite() or life <= 0.0:
		return
	var soft: bool = fx.reduce_flashing
	if book and power >= fx.FLASH_I and life <= 0.6:
		if not fx.flash_at(p, t, size, SH.flash_sprite_floor(0, px), life):
			soft = true
			power = minf(power, 3.0) * 0.4
			life = maxf(life * 3.0, 0.4)
	elif soft:
		power = minf(power, 1.25)
	var axis := n.normalized() if n.length_squared() > 1e-4 else Vector3.UP
	BOOK.draw(fx, "lw_muzzle_pop", p, axis, t, size, life, col, power, vel, 1.0, 0.0, px, src, 1.0 if soft else 0.0)


# fx_death._core_flash_inner, the staged core (cruiser and capital deaths, small staged deaths): the card is `flash`.
static func death_core(fx, flash: MeshInstance3D, p: Vector3, px: float, divisor: float, soft: bool, col: Color, src = null) -> void:
	var key := PILOT.death_key(src)
	if not key.is_empty() and PILOT.flash(fx, key, flash, p, Vector3.UP, src):
		return
	var mat := flash.material_override as ShaderMaterial
	var extent: float = float(mat.get_shader_parameter("extent"))
	_dress(fx, mat, p, Vector3.UP, extent, divisor, px, fx.now, col, not soft)


# fx_death._blast_inner: a chain blast or cook-off on the plating (normal n).
static func blast(fx, pic: MeshInstance3D, p: Vector3, n: Vector3, px: float, divisor: float, soft: bool, col: Color) -> void:
	pass


# fx_weapons._staged_hit, the flash picture (not the fire body): a torpedo or heavy hit.
static func hit(fx, mi: MeshInstance3D, p: Vector3, n: Vector3, centre: Vector3, t: float, px: float, divisor: float,
		soft: bool, col: Color, surface := false, star_cap := false) -> void:
	var mat := mi.material_override as ShaderMaterial
	var extent: float = float(mat.get_shader_parameter("extent"))
	mi.global_position = p + (centre - p) * 0.35
	if star_cap:
		# The caller already sized the glass card. Do not stack a white pinpoint or a second light.
		return
	_dress(fx, mat, p, n, extent, divisor, px, t, col, not soft, Vector3.ZERO, surface)
