extends SceneTree
# Issue 4725 (Refs 4631): the Meridian arc blast lights itself, on the real cards and the real shader text.
#   DOORS  every way in (split, pop, seam blast, death core, hit) draws a card that scene light cannot change, bright or soft,
#          and the other six sheets never do
#   REUSE  a card that changes sheet, in a pool or bound again in place, ends with that sheet's own three values
#   LIGHT  the shader's own lines, run on a live card: the corona is blue, the filament glows, and a soft card stays under the
#          old brightness ceiling. Reduce Flashing draws the old scene-lit card to the pixel
#   LOW    Low (and so safe mode) draws the old card, also for a hit that goes off bright there
#   LENS   a Meridian death core keeps the zoomed-in lens sharp while it plays (R601), a hit does not
# Run: godot --headless --path godot --script res://fx/test/meridian_self_lit_check.gd
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const CORE := preload("res://fx/layers/core.gd")
const CARDS := preload("res://fx/fx_death_vfx.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const RIG := preload("res://render/camera_rig.gd")

const ARC := "death_meridian_arc_blast"
const GAIN := 0.75                              # the battle's fx_gain under AgX (render/look.gd)
const CORONA := Color(31 / 255.0, 153 / 255.0, 239 / 255.0)     # the mean of the sheet's blue pixels, measured from its colour file
const FILAMENT := Color(195 / 255.0, 233 / 255.0, 250 / 255.0)  # and of its white ones
const FRAME := 1.0 / 60.0

var failures := 0
var sections := 0


# Runs the fragment's own lines on the CPU with a live card's own uniforms.
class Pixel extends "res://tools/ci/vertex_probe.gd":
	const STEPS := [["float calm = ", ";"], ["float power = ", ";"], ["float H = ", ";"], ["float luma = dot(", "soft_env;"]]

	# scene: smoke_rgb and n_lit are what the scene's light does to the card. age is in seconds, fx_calm is Reduce Flashing.
	func shade(mat: ShaderMaterial, gas: Color, scene: float, age := 0.0, calm := 0.0) -> Color:
		var code := mat.shader.code
		env.merge({"gas": Vector4(gas.r, gas.g, gas.b, gas.a), "smoke_rgb": Vector3(scene, scene, scene), "n_lit": lerpf(0.9, 1.12, scene),
			"t": age, "fx_calm": calm, "fade_in": 1.0, "fade": 1.0, "depth_soft": 1.0, "soft_env": 1.0}, true)
		for step: Array in STEPS:
			var from := code.find(step[0])
			var to := code.find(step[1], from)
			if from < 0 or to < 0:
				trouble = "shader text not found: " + step[0]
				return Color.BLACK
			_body = _parse("void vertex() {\n%s\n}\n" % code.substr(from, to + step[1].length() - from))["body"]
			run({})
		if not trouble.is_empty():
			return Color.BLACK
		var col: Vector3 = env["col"]
		return Color(col.x, col.y, col.z, env["alpha"])

	func _call(name: String, a: Array) -> Variant:
		match name:
			"dot": return a[0].dot(a[1])
			"step": return float(a[1] >= a[0])
			"min" when a[0] is Vector3: return a[0].min(a[1])
		return super(name, a)


func _init() -> void:
	GUARD.arm(self, "meridian_self_lit_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok:
		failures += 1


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	_doors()
	_reuse()
	_light()
	_low()
	_lens()
	_check(sections == 5, "all five sections ran to their end (%d)" % sections)
	FX.clear_static()
	await process_frame
	print("MERIDIAN_SELF_LIT " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures else 0)


# ---------------------------------------------------------------- the stage

func _effects(quality := "high", cam: Camera3D = null) -> FX:
	var world := Node3D.new()
	root.add_child(world)
	if cam == null:
		cam = Camera3D.new()
		cam.position = Vector3(0, 120, 120)
	world.add_child(cam)
	if not cam is RIG:
		cam.look_at(Vector3.ZERO)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": quality, "camera": cam, "shake": 0.0, "unit": 1.0, "seed": 4725})
	return fx


func _strike_stage(fx: FX) -> void:
	fx.release()
	fx.get_parent().free()


func _ship(fx: FX, faction: String) -> Object:
	var holder := Node3D.new()
	fx.get_parent().add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 4, 6)
	box.subdivide_width = 11
	box.subdivide_height = 2
	box.subdivide_depth = 3
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	fx.add_ship(faction, holder, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": [mi]})
	return fx.ship(faction)


func _live(node: Node, out: Array[MeshInstance3D]) -> Array[MeshInstance3D]:
	if node is MeshInstance3D and node.has_meta("core_atlas_kind") and node.get_meta("pic_live", true):
		out.append(node)
	for child in node.get_children():
		_live(child, out)
	return out


func _wait(fx: FX, seconds: float) -> void:
	for i in ceili(seconds * 30.0):
		fx.step(1.0 / 30.0)


# The cards one door draws. The last door's cards have gone back before it opens, and its own have when it returns.
func _cards(fx: FX, door: Callable) -> Array[MeshInstance3D]:
	var before := _live(fx.get_parent(), [])
	door.call()
	fx.step(0.03)
	var out := _live(fx.get_parent(), [])
	return out.filter(func(card: MeshInstance3D) -> bool: return not before.has(card))


func _sheet(card: MeshInstance3D) -> String:
	return CORE._stage2(str(card.get_meta("core_atlas_kind", "")))


# The three values are really on the card, not left to the shader's default: a card's last sheet can sit under them.
func _own_light(m: ShaderMaterial, asset: String, lit := true) -> bool:
	var row: Dictionary = CARDS.spec(asset)
	var arc := asset == ARC
	var on: Variant = m.get_shader_parameter("self_lit")
	return on is bool and on == (arc and lit) \
		and m.get_shader_parameter("arc_corona") == (row.get("arc_corona") if arc else Vector3.ONE) \
		and m.get_shader_parameter("arc_core") == (row.get("arc_core") if arc else Vector3.ONE)


func _all_own(cards: Array[MeshInstance3D], lit := true) -> bool:
	return not cards.is_empty() and cards.all(func(card: MeshInstance3D) -> bool:
		return _own_light(card.material_override, _sheet(card), lit))


func _material(card: MeshInstance3D) -> ShaderMaterial:
	return card.material_override as ShaderMaterial


# Whether the card's own pixels are electric blue and white under any sky, with Reduce Flashing off.
func _lights_itself(card: MeshInstance3D) -> bool:
	var m := _material(card)
	var pixel := Pixel.new(m, {"fx_gain": GAIN})
	var ok := true
	for gas: Color in [CORONA.srgb_to_linear(), FILAMENT.srgb_to_linear()]:
		ok = ok and pixel.shade(m, gas, 0.1) == pixel.shade(m, gas, 1.9)
	var blue := pixel.shade(m, CORONA.srgb_to_linear(), 0.4)
	return ok and blue.b >= blue.g * 5.0 and blue.b > 0.0 and pixel.trouble.is_empty()


# ---------------------------------------------------------------- the ways in

func _hit(fx: FX, s: Object) -> void:
	WEAP._impact_at(fx, "macro", 3, s, {"p": Vector3(0, 2, 0), "n": Vector3.UP, "gk": 1.0, "tk": 1.0}, fx.now, s.fac.damage_glow,
		Vector3.DOWN, {"hull": 25.0, "crit": true}, 1.0, 0.0, false, LAYERS.mod("impact"))


func _meridian_doors(fx: FX, s: Object) -> Dictionary:
	var p := Vector3(0, 2, 0)
	var piece := Node3D.new()
	fx.get_parent().add_child(piece)
	return {
		"split": func() -> void: MERIDIAN.split(fx, s, p, Vector3.RIGHT, false, s.xf(), 30.0),
		"split on a wreck piece": func() -> void: MERIDIAN.split(fx, s, p, Vector3.RIGHT, false, s.xf(), 30.0, p, false, piece),
		"pop": func() -> void: MERIDIAN.pop(fx, s, p, Vector3.UP, fx.now, false, s.xf(), 0.5),
		"tell": func() -> void: MERIDIAN.tell_beat(fx, s, p, Vector3.UP, s.xf(), 3),
		"seam blast": func() -> void: DEATH._seam_card(fx, s, p, Vector3.UP, "cruiser", 0.86, s.xf(), null, "seam_blast", 1, 0.62),
		"death core": func() -> void: CORE.death_body(fx, s, p, Vector3.UP, fx.now, "cruiser", false, s.xf()),
		"hit": func() -> void: _hit(fx, s),
	}


func _doors() -> void:
	print("-- DOORS")
	var fx := _effects()
	var doors := _meridian_doors(fx, _ship(fx, "meridian"))
	for door: String in doors:
		var cards := _cards(fx, doors[door])
		_check(_all_own(cards) and cards.all(func(card: MeshInstance3D) -> bool: return _sheet(card) == ARC),
			"%s: %d self-lit arc blast card(s)" % [door, cards.size()])
		_check(cards.all(_lights_itself), "%s: blue and white under any sky (%s)" % [door,
			"soft" if _material(cards[0]).get_shader_parameter("soft_flash") > 0.0 else "bright"])
		_wait(fx, 1.2)
	var seen := {}
	for faction: String in ["sunward", "hullbreakers", "eclipse", "glasswrights", "chorus"]:
		var s := _ship(fx, faction)
		var p := Vector3(0, 2, 0)
		var cards := _cards(fx, func() -> void:
			CORE.death_body(fx, s, p, Vector3.UP, fx.now, "cruiser", false, s.xf())
			DEATH._seam_card(fx, s, p, Vector3.UP, "cruiser", 0.86, s.xf(), null, "seam_blast", 1, 0.62)
			if faction == "chorus":
				CARDS.emit_chorus_ichor(fx, s, p, Vector3.UP, fx.now, 8.0)
			_hit(fx, s))
		for card in cards:
			seen[_sheet(card)] = true
		_check(_all_own(cards) and not seen.has(ARC), "%s: none of its %d cards light themselves" % [faction, cards.size()])
		_wait(fx, 1.4)
	_check(seen.size() == CARDS.ASSETS.size() - 1, "all %d other sheets were drawn (%s)" % [CARDS.ASSETS.size() - 1, ", ".join(seen.keys())])
	_strike_stage(fx)
	sections += 1


# ---------------------------------------------------------------- reused cards

func _reuse() -> void:
	print("-- REUSE")
	var fx := _effects()
	var others := CARDS.ASSETS.keys().filter(func(asset: String) -> bool: return asset != ARC)
	# One pool serves every blast card, so the same picture goes round the factions.
	var seam := func(asset: String) -> MeshInstance3D:
		var card := CARDS.emit_seam_blast(fx, null, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", 0.86, false, null, null, "seam_blast", 1, 0.5,
			0.0, 1.0, asset, 0.0, Color.WHITE)
		_check(_own_light(_material(card), asset), "blast pool: %s has its own light" % asset)
		_wait(fx, 1.0)
		return card
	var first: MeshInstance3D = seam.call(ARC)
	for asset: String in others:
		_check(seam.call(asset) == first and seam.call(ARC) == first, "blast pool: arc blast, %s and arc blast shared one picture" % asset)
	# The core pool keeps one set of pictures per sheet and does not clear them.
	var cores := {}
	for faction: String in ["meridian", "sunward", "meridian", "eclipse", "meridian"]:
		var card := _cards(fx, func() -> void: CORE.death_body(fx, null, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", false, null, 1.0, 0.5, faction))[0]
		_check(_own_light(_material(card), _sheet(card)), "core pool: a %s core has its own light" % faction)
		_check(cores.get_or_add(faction, card) == card, "core pool: and it is the same picture as last time")
		_wait(fx, 1.0)
	# Nothing clears a material that is bound again in place (core.gd _body does this), so every value must be written.
	var m := CORE._material(fx, ARC)
	for asset: String in others:
		CARDS.bind_asset(fx, m, asset)
		var off := _own_light(m, asset)
		CARDS.bind_asset(fx, m, ARC)
		_check(off and _own_light(m, ARC), "bound again in place: arc blast, %s, arc blast" % asset)
	_strike_stage(fx)
	sections += 1


# ---------------------------------------------------------------- the light itself

func _light() -> void:
	print("-- LIGHT")
	var fx := _effects()
	var s := _ship(fx, "meridian")
	var m := _material(_cards(fx, _meridian_doors(fx, s)["split"])[0])
	_check(m.get_shader_parameter("intensity") == 5.0 and m.get_shader_parameter("soft_flash") == 0.0, "the split went off bright, at its own power")
	var arc := Pixel.new(m, {"fx_gain": GAIN})
	var old := Pixel.new(m, {"fx_gain": GAIN})
	old.env["self_lit"] = false

	var corona := CORONA.srgb_to_linear()
	var filament := FILAMENT.srgb_to_linear()
	var blue := arc.shade(m, corona, 0.4)
	var white := arc.shade(m, filament, 0.4)
	_check(blue.b >= blue.g * 5.0 and blue.g < corona.g, "the corona is electric blue, not pale (%.3f, %.3f, %.3f)" % [blue.r, blue.g, blue.b])
	_check(blue.b > 1.0, "and bright enough to glow (blue %.2f)" % blue.b)
	_check(white.get_luminance() > 2.0 and white.r > 0.8 and white.b < white.r * 6.0,
		"the filament is white hot (%.2f, %.2f, %.2f)" % [white.r, white.g, white.b])
	var cooled := arc.shade(m, filament, 0.4, 0.6)
	_check(cooled.get_luminance() < white.get_luminance() * 0.8 and arc.shade(m, corona, 0.4, 0.6).is_equal_approx(blue),
		"the filament cools after the flash (%.2f to %.2f), the corona stays" % [white.get_luminance(), cooled.get_luminance()])

	var steps := [0.0, 0.014, 0.1, 0.16, 0.3, 0.58, 0.8, 1.0]
	var moved := 0
	var broken := 0
	var alpha := 0
	var calm_moved := 0
	var old_moved := 0
	for r: float in steps:
		for g: float in steps:
			for b: float in steps:
				var gas := Color(r, g, b, 0.6)
				var dark := arc.shade(m, gas, 0.1)
				var bright := arc.shade(m, gas, 1.9)
				var was_dark := old.shade(m, gas, 0.1)
				moved += int(dark != bright)
				old_moved += int(was_dark != old.shade(m, gas, 1.9))
				broken += int(minf(dark.r, minf(dark.g, dark.b)) < 0.0 or not is_finite(dark.r + dark.g + dark.b)
					or (gas.r + gas.g + gas.b == 0.0 and dark.r + dark.g + dark.b != 0.0))
				alpha += int(dark.a != was_dark.a or dark.a <= 0.0)
				calm_moved += int(arc.shade(m, gas, 0.4, 0.1, 1.0) != old.shade(m, gas, 0.4, 0.1, 1.0))
	_check(moved == 0 and old_moved > 400, "sun, ambient, combat light and relief change none of 512 colours (%d), and %d on the old card" % [moved, old_moved])
	_check(broken == 0, "no colour is negative, and black stays black (%d)" % broken)
	_check(alpha == 0, "the card's shape and alpha are the old ones (%d)" % alpha)
	_check(calm_moved == 0, "Reduce Flashing, turned on while it plays, draws the old card exactly (%d of 512 differ)" % calm_moved)
	_wait(fx, 1.2)

	# A flash the budget refused, and every follow-on seam blast, goes out soft. It keeps the colour, never the brightness: no
	# channel passes what the old soft card gave plain white in full light.
	var soft := _material(_cards(fx, func() -> void: MERIDIAN.split(fx, s, Vector3.ZERO, Vector3.RIGHT, true, s.xf(), 30.0))[0])
	var soft_arc := Pixel.new(soft, {"fx_gain": GAIN})
	var soft_old := Pixel.new(soft, {"fx_gain": GAIN})
	soft_old.env["self_lit"] = false
	var top := soft_old.shade(soft, Color.WHITE, 1.0).r
	var over := 0
	var soft_moved := 0
	for i in 21:
		var gas := corona.lerp(filament, i / 20.0)
		var lit := soft_arc.shade(soft, gas, 0.4)
		over += int(lit.r > gas.r * top or lit.g > gas.g * top or lit.b > gas.b * top)
		soft_moved += int(soft_arc.shade(soft, gas, 0.4, 0.0, 1.0) != soft_old.shade(soft, gas, 0.4, 0.0, 1.0))
	_check(soft.get_shader_parameter("soft_flash") == 1.0 and top > 0.0 and over == 0, "a soft card stays under the old soft ceiling (%d of 21 pass it)" % over)
	_check(soft_arc.shade(soft, filament, 0.4).get_luminance() <= soft_old.shade(soft, filament, 1.0).get_luminance()
		and soft_arc.shade(soft, corona, 0.4).get_luminance() <= soft_old.shade(soft, corona, 1.0).get_luminance(), "and is no brighter to the eye than it was in full light")
	_check(soft_moved == 0, "under Reduce Flashing it is the old card exactly (%d of 21 differ)" % soft_moved)
	var trouble: String = arc.trouble + old.trouble + soft_arc.trouble + soft_old.trouble
	_check(trouble.is_empty(), "the shader's lines ran" if trouble.is_empty() else "the shader's lines ran: " + trouble)
	_strike_stage(fx)
	sections += 1


# ---------------------------------------------------------------- Low

func _low() -> void:
	print("-- LOW")
	var fx := _effects("low")
	var doors := _meridian_doors(fx, _ship(fx, "meridian"))
	for door: String in doors:
		var cards := _cards(fx, doors[door])
		_check(_all_own(cards, false), "%s: the old card on Low (%d)" % [door, cards.size()])
		if door == "hit":
			_check(cards.all(func(card: MeshInstance3D) -> bool: return _material(card).get_shader_parameter("soft_flash") == 0.0),
				"and it went off bright, the card with the most to change")
		_wait(fx, 1.2)
	_strike_stage(fx)
	sections += 1


# ---------------------------------------------------------------- the lens

func _blur(cam: Camera3D) -> float:
	var lens := cam.attributes as CameraAttributesPractical
	return lens.dof_blur_amount if lens != null and lens.dof_blur_far_enabled else 0.0


# Steps the effects, then the camera, as a battle frame does. Returns [frames with a card playing, blurred ones, blur at the end].
func _watch(fx: FX, cam: RIG, seconds: float) -> Array:
	var playing := 0
	var blurred := 0
	for i in int(seconds * 60.0):
		fx.step(FRAME)
		cam._process(FRAME)
		for card in _live(fx.get_parent(), []):
			var age: float = fx.now - float(_material(card).get_shader_parameter("born"))
			if age >= 0.0 and age < float(_material(card).get_shader_parameter("lifetime")):
				playing += 1
				blurred += int(_blur(cam) > 0.0)
	return [playing, blurred, _blur(cam)]


func _lens() -> void:
	print("-- LENS")
	var cam := RIG.new()
	var fx := _effects("high", cam)
	cam.set_process(false)
	cam.input_enabled = false
	cam.cinema_zoom_dof = true
	cam.r = 26.0
	cam.snap()
	cam._process(FRAME)
	var zoom := _blur(cam)
	_check(zoom > 0.04, "zoomed in, the far blur is on (%.3f)" % zoom)
	var p := Vector3(0, 4, 0)
	CORE.hit_body(fx, null, p, Vector3.UP, fx.now, 0.46, 80.0, false, 2.66, Color.WHITE, false, 0.0, null, "", 0.0, Vector3.ZERO, "meridian")
	var hit := _watch(fx, cam, 0.8)
	_check(hit[0] > 20 and hit[1] == hit[0], "a hit leaves the lens alone on all %d frames" % hit[0])
	# Booked ahead, so the hold has to cover the wait as well.
	CORE.death_body(fx, null, p, Vector3.UP, fx.now + 1.2, "cruiser", false, null, 1.0, 0.66, "meridian")
	var core := _watch(fx, cam, 5.0)
	_check(core[0] > 35 and core[1] == 0, "a Meridian death core is sharp on all %d frames (%d blurred)" % [core[0], core[1]])
	_check(core[2] >= zoom - 0.0001, "and the zoom's blur comes back after it")
	_strike_stage(fx)
	sections += 1
