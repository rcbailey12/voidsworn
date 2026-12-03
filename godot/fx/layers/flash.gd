# Issue 2419, the FLASH layer of the layer-split effects experiment. Loaded only when VS_LAYER_SPLIT names "flash"
# (fx/fx_layers.gd); with the switch off nothing here is parsed and the game is today's.
#
# The first white light of a big death core, a cook-off (chain) blast and a heavy hit, judged up close (camera 26):
#  1. Tight card. The baked flash card is sized in pixels at the battle camera (extent = px at 170) with the same pixel
#     floor (min_pixels). Up close the world extent won, so the card grew into a white cloud over a third of the hull.
#     Here the world extent is cut to CLOSE_SHARE; the pixel floor is untouched, so at the battle camera the card is
#     the size it was, and near the ship it is a compact burst on the plating.
#  2. Pinpoint. A white-hot point (the DEATH_CORE sprite) sits on the plate for the first tenth of a second, so the eye
#     finds where the light comes from. Near white for every faction (the tint only edges it).
#  3. Hull kiss. A short, tight light just off the plate puts a hot spot on the hull round the flash. Its peak stays
#     under fx.FLASH_LIGHT, so it never counts as a flash; a refused flash or Reduce Flashing gets none (light() still
#     softens one already queued when the setting changes).
# Nothing here books a flash of its own: the pinpoint (smaller than its parent card, inside its area) and the kiss ride on
# the permit and the booked area the parent flash already got, and a softened
# or refused parent gets no pinpoint and no kiss. Quality "low" keeps only the tight card (no extra sprite or light).
extends RefCounted

const PILOT := preload("res://fx/layers/pilot.gd")

const SPR_DEATH_CORE := 24
const CLOSE_SHARE := 0.42     # share of the battle-camera world extent the card keeps (the pixel floor keeps 170)
const PIN_LIFE := 0.11        # seconds: inside the 0.25 s full-heat cap with room to spare
const PIN_I := 4.5            # r4: was 6.0 (Neon on issue 2443: white blobs at camera 170)
const PIN_SHARE := 0.34       # the pinpoint's size as a share of the drawn card up close
const PIN_WHITE := 0.82       # how far the pinpoint's tint is pulled to white
const KISS_PEAK := 4.5        # r4: was 7.6, parked just under fx.FLASH_LIGHT (8.0); now well under it
const PIN_FLOOR := 0.12       # r4: the pinpoint's pixel floor as a share of the parent card's (was 0.2)
const KISS_LIFE := 0.16
const KISS_LIFT := 0.06       # share of the card's world extent the kiss light sits off the plate
const KISS_REACH := 0.55      # ... and how far it carries, as a share of that extent


static func _white(c: Color, k: float) -> Color:
	return Color(c.r, c.g, c.b).lerp(Color(1, 1, 1), k)


# The shared part: tighten the card, then the pinpoint and the kiss. `extent` is the card's world extent as the caller
# set it (before the size divisor); `n` the plate's outward normal (UP when unknown); `bright` the parent's permit.
static func _to_cam(fx, p: Vector3) -> Vector3:
	if fx.camera == null or not is_instance_valid(fx.camera):
		return Vector3.UP
	var d: Vector3 = fx.camera.global_position - p
	return d.normalized() if d.length() > 1e-3 else Vector3.UP


static func _cam_dist(fx, p: Vector3) -> float:
	if fx.camera == null or not is_instance_valid(fx.camera):
		return INF
	return fx.camera.global_position.distance_to(p) / maxf(fx.unit, 1e-4)


# r2: the pinpoint sits a little toward the camera, along the line of sight, so it is drawn where the
# flash is (same screen spot) but is not buried in the plating or the torn wreck (r1: the death core's pinpoint was
# hidden inside the hull). The shift is capped well short of the camera. r2 also moved the death core's card this way;
# it then covered the whole wreck in warm haze up close, so r3 leaves the card where it was.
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
		# the pinpoint: a third of the drawn card up close, its pixel floor a fifth of the card's at the battle camera
		var s: float = drawn * PIN_SHARE / u
		var pin := p if surface else _toward(fx, on_plate, drawn * 0.7)
		fx._emit_spr(pin, t, PIN_LIFE, _white(col, PIN_WHITE), PIN_I, s, s * 0.75,
			SPR_DEATH_CORE, vel, 0.0, 0.0, 0.0, maxf(px * PIN_FLOOR, 1.0))
	# A refused or calm flash gets no kiss: its own light already gives the soft lift (a shape 3 light is not dimmed
	# again by Reduce Flashing, so a calm kiss would have been the brightest light there; hit_recipe_check caught it).
	if bright and not fx.reduce_flashing:
		var light := p if surface else _toward(fx, on_plate, drawn * 0.2)
		fx.light(light, t, KISS_LIFE, KISS_PEAK, _white(col, 0.55), 0,
			maxf(drawn * KISS_REACH / u, 3.0))


# fx_death._core_flash_inner, the staged core (cruiser and capital deaths, small staged deaths): the card is `flash`.
static func death_core(fx, flash: MeshInstance3D, p: Vector3, px: float, divisor: float, soft: bool, col: Color, src = null) -> void:
	var key := PILOT.death_key(src)
	if not key.is_empty() and PILOT.flash(fx, key, flash, p, Vector3.UP, src):
		return
	var mat := flash.material_override as ShaderMaterial
	var extent: float = float(mat.get_shader_parameter("extent"))
	_dress(fx, mat, p, Vector3.UP, extent, divisor, px, fx.now, col, not soft)


# fx_death._blast_inner: a chain blast or cook-off on the plating (normal n). r3: its card keeps today's size; the
# tight card hid the Glasswright chain blasts' soft prism glow inside the hull (r1, r2). r4: no pinpoint or kiss either
# (Neon on issue 2443): chain blasts are not shrunk, so the extra white point and second light read as white blobs and
# doubled blast lights at camera 170. A chain blast is today's blast; the call stays so a later pass can dress it.
static func blast(fx, pic: MeshInstance3D, p: Vector3, n: Vector3, px: float, divisor: float, soft: bool, col: Color) -> void:
	pass


# fx_weapons._staged_hit, the flash picture (not the fire body): a torpedo or heavy hit. The card floated up to 1.1 k off
# the plate (the fire body's lift); the tight card sits at a third of that, so it starts on the ship.
static func hit(fx, mi: MeshInstance3D, p: Vector3, n: Vector3, centre: Vector3, t: float, px: float, divisor: float,
		soft: bool, col: Color, surface := false, star_cap := false) -> void:
	var mat := mi.material_override as ShaderMaterial
	var extent: float = float(mat.get_shader_parameter("extent"))
	mi.global_position = p + (centre - p) * 0.35
	if star_cap:
		# Keep the tight card but don't stack a white pinpoint and a second light over the translucent glass hit.
		mat.set_shader_parameter("extent", extent * CLOSE_SHARE)
		return
	_dress(fx, mat, p, n, extent, divisor, px, t, col, not soft, Vector3.ZERO, surface)
