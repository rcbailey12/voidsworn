extends SceneTree
# Issue 4602 (VFX blur sweep, Track E): each blurry source stays replaced by its sharp one. Core kinds draw the 4096 px
# Stage 2 sheets, the six crystal, bone and void plumes are 2048 px, every combat vent and burning tick plays the whole 4K
# damage_vent cell, and a battle loads no stock death picture that nothing draws. Everything is read from materials and
# caches the game itself built. A gun vent's gas is also followed to the screen, so it cannot reach back over the ship.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const CORE := preload("res://fx/layers/core.gd")
const DEATH := preload("res://fx/fx_death.gd")
const DEATH_VFX := preload("res://fx/fx_death_vfx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const STATUS := preload("res://fx/fx_status_tick.gd")
const THRUST := preload("res://fx/thrust_profile.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const VERTEX := preload("res://tools/ci/vertex_probe.gd")
const RIG := preload("res://render/camera_rig.gd")
const SH := preload("res://fx/fx_shaders.gd")

const CORE_ROWS := {
	"sunward_hit": "death_sunward_core",
	"core_hullbreaker": "death_hullbreaker_core",
	"core_eclipse": "death_eclipse_void",
	"core_wing": "death_sunward_core",
	"core_station": "death_sunward_core",
}
const VENT := "res://fx/atlases/death_vfx/damage_vent/damage_vent_"
const DEATH_STOCK := "res://fx/atlases/death/"
const FULL_CELL := Vector4(0.0, 0.0, 1.0, 1.0)
const BURST_CROP := Vector4(0.38, 0.38, 0.24, 0.24)
const CHANNELS := ["color", "flow", "thickness"]
const PARTS := 10
const SCREEN := Vector2(1280, 720)
const LENS := 24.0
const BATTLE_LENS := 45.0
const CARD_FRAMES := 15   # the 16th is fully faded
const ALPHAS := [0.10, 0.50]   # the faint and the solid edge of the gas
# Where the camera stands: degrees round the board from +Z towards +X, and degrees above it. The first looks at a straight
# shot side on. (30, 15) is Codex's round 2 view, (-15, 13) and (90, 87.135211) its round 3 views, which look nearly down
# the jet, and the rest are the other sides.
const VIEWS := [Vector2(-90, 0), Vector2(-90, 45), Vector2(-45, 0), Vector2(-135, 0), Vector2(30, 15), Vector2(150, 15),
	Vector2(-15, 13), Vector2(90, 87.135211)]
const DIRECTIONS := 72   # spread evenly over the whole sphere, on top of a ring close round the jet
const RING := [0.6, 1.5, 2.7, 4.0, 10.0]   # degrees off the jet
const SPOTS := [Vector2.ZERO, Vector2(0.55, 0.2), Vector2(-0.3, -0.38), Vector2(-0.65, 0.35)]   # hole on screen, as tangents
const HOLD := 40.0   # how far from its hole, in pixels at camera 26, a plume seen side on may start (the old picture: 30)
# How much of a jet the camera sees, as a share of its length. Under END_ON it is seen from its end, where it is a
# round cloud sliding onto its hole, so up to half of that cloud (END_SPILL, in pixels at camera 26) lies on the far side.
const END_ON := 0.045
const END_SPILL := 36.0
const POLE := [0.0, 0.0001, 0.005, 0.01, 0.02, 0.05, 0.15]
const STEP := 1.0 / 60.0
const STEP_PX := 1.0   # the most a puff's gas may move in one frame while the camera stands still and looks nearly down the jet
const TURN_PX := 45.0   # and in one degree of camera travel past the jet's end, at camera 26. A flip is over 1,000
const ORBIT := 0.00225   # half of Codex's orbit step across the end, a quarter of a degree in all, in radians
const ORBIT_PX := [1.0, 5.0]   # the most gas may move in it: the first puff's (a flip was 26), and that of any puff, the
# last of which has flown 10 units nearer the camera by its end
const ALL_JET := 0.18   # from here the picture is only drawn along its jet. Under 0.04 it is only drawn square to the screen
const SPREAD := [0.07, 0.09]   # how far the end view's gas may lie from its hole on average, in card sizes: in the first cell,
# which would be 0.096 drawn as two halves, and in any
const ART_SHOWS := 0.02   # the least a change to the art may change the end view, out of 1
# The burning tick, as Astra measured it in round 7: a deck leaning 11 degrees, 211 ms in, and a camera pitching across the end.
const TICK_LEAN := 11.0
const TICK_AGE := 0.211
const TICK_PITCH := [0.19973, 0.20423]
const TICK_PX := {26.0: 2.0, 170.0: 1.0}   # the most its gas may move, by camera
const ALONG := 0.45   # from here a flame is drawn exactly as the shared flipbook shader draws one

# The vertex probe for one card. Most runs only ask for another point of a card that is otherwise as it was, so those run just
# the statements VERTEX has a part in, over what the last run left. Every 40th is held against the whole step.
class Card extends "res://tools/ci/vertex_probe.gd":
	var _whole := PackedStringArray()
	var _few := PackedStringArray()
	var _last := {}
	var _short := 0

	func run(inputs: Dictionary) -> Dictionary:
		if _whole.is_empty():
			_whole = _body
			_few = _touched_by("VERTEX")
		var rest := inputs.duplicate()
		rest.erase("VERTEX")
		var again := rest == _last
		_last = rest
		_body = _few if again else _whole
		super({"VERTEX": inputs["VERTEX"]} if again else inputs)
		_short += int(again)
		if again and _short % 40 == 1 and trouble.is_empty():
			var was := env.duplicate(true)
			_body = _whole
			super(inputs)
			if was != env:
				trouble = "a short run of the vertex step differs from the whole of it"
		return env

	func _touched_by(name: String) -> PackedStringArray:
		var parts: Array[PackedStringArray] = []
		var writes: Array[PackedStringArray] = []
		var from := 0
		var depth := 0
		for i in _body.size():
			depth += int(_body[i] in ["(", "{", "["]) - int(_body[i] in [")", "}", "]"])
			if depth == 0 and _body[i] in [";", "}"] and (i + 1 == _body.size() or _body[i + 1] != "else"):
				parts.append(_body.slice(from, i + 1))
				from = i + 1
		for part in parts:
			var to := PackedStringArray()
			for i in part.size():
				if part[i] in ["=", "+=", "-=", "*=", "/="]:
					var at := i - 1
					if part[at] == "]":
						at = part.rfind("[", at) - 1
					elif at >= 2 and part[at - 1] == ".":
						at -= 2
					to.append(part[at])
			writes.append(to)
		var moved := {name: true}
		var hit := func(part: PackedStringArray) -> bool: return Array(part).any(func(word: String) -> bool: return moved.has(word))
		var count := 0
		while count != moved.size():
			count = moved.size()
			for i in parts.size():
				if hit.call(parts[i]):
					for made in writes[i]:
						moved[made] = true
					for j in range(i + 1, parts.size()):   # what it read then must not have changed since
						for made in writes[j]:
							if made in parts[i]:
								moved[made] = true
		var out := PackedStringArray()
		for part in parts:
			if hit.call(part):
				out.append_array(part)
		return out


# The vertex probe, taught to read pictures, so the fragment's own lines can be run on the real art as well. A picture is what
# _bytes returns, a {"flat": Vector4} of one colour, one turned over ("negative"), or a {"lump": true}: in every cell, thickest
# in the middle. `strays` counts gas read from any cell but the two being shown.
class Lines extends "res://tools/ci/vertex_probe.gd":
	var strays := 0

	func _call(name: String, a: Array) -> Variant:
		match name:
			"texture": return _read(a[0], a[1])
			"floor": return floorf(a[0])
			"sqrt": return sqrt(a[0])
			"mod": return fposmod(a[0], a[1])
			"clamp" when a[0] is Vector2: return (a[0] as Vector2).clamp(a[1], a[2])
		return super(name, a)

	func _read(picture: Dictionary, uv: Vector2) -> Vector4:
		if is_same(picture, env["atlas"]) and float(int(uv.y * 4.0) * 4 + int(uv.x * 4.0)) not in [env["a"], env["b"]]:
			strays += 1
		if picture.has("lump"):
			return Vector4.ONE * maxf(1.0 - (uv * 4.0 - (uv * 4.0).floor() - Vector2(0.5, 0.5)).length() * 2.0, 0.0)
		if picture.has("flat"):
			return picture["flat"]
		var wide: int = picture["wide"]
		var data: PackedByteArray = picture["data"]
		var x := clampf(uv.x * wide - 0.5, 0.0, wide - 1.001)
		var y := clampf(uv.y * wide - 0.5, 0.0, wide - 1.001)
		var at := (int(y) * wide + int(x)) * 4
		var fx := x - int(x)
		var fy := y - int(y)
		var out := Vector4.ZERO
		for near: Array in [[at, (1.0 - fx) * (1.0 - fy)], [at + 4, fx * (1.0 - fy)], [at + wide * 4, (1.0 - fx) * fy], [at + wide * 4 + 4, fx * fy]]:
			var k: int = near[0]
			out += Vector4(data[k], data[k + 1], data[k + 2], data[k + 3]) * near[1] / 255.0
		return Vector4.ONE - out if picture.has("negative") else out


var failures := 0
var checks := 0
var _gas := {}   # each picture is read once
var _pixels := {}
var _bakes := {}   # where the gas lies in the picture, and in the view from its end, by age
var _ends := {}
var _edges := {}   # how far out the end view's faint edge reaches
var _handovers := {}   # the shader lines that draw a card's end view, ready to run
var _pieces := {}   # and any other of its lines a check has asked for
var done := 0   # a part that stops early leaves this short, so it can never read as a pass


func _init() -> void:
	GUARD.arm(self, "vfx_blur_sweep_track_e_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok:
		failures += 1


func _run() -> void:
	await process_frame
	var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	STATIC_CACHES.clear_all()
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 120, 120)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	_plumes()
	_common_list()
	var fx := _new_fx(world, cam)
	var ship = _add_ship(fx, world, "s1", "sunward", Vector3(-20, 0, 0))
	_add_ship(fx, world, "c1", "hullbreakers", Vector3(20, 0, 0))
	await fx.warmup(cam, 0)
	_warmed_battle(fx)
	_cores(fx)
	await _vents(fx, ship)
	fx.release(false)
	fx.free()
	await _gun_vents(world, cam)
	await _end_on(world, cam, false)
	await _end_on(world, cam, true)
	await _tick_end_on(world, cam, false)
	await _tick_end_on(world, cam, true)
	world.free()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	for _i in 4:
		await process_frame
	var left := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(left == 0 and orphans == 0, "no orphan nodes before or after (%d, %d)" % [orphans, left])
	_check(done == PARTS, "all %d parts ran to their end (%d)" % [PARTS, done])
	print("VFX_BLUR_SWEEP_TRACK_E %s: %d checks, %d failures" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)


func _new_fx(world: Node3D, cam: Camera3D, director := false) -> FX:
	HULL.pause_late_watch()
	HULL.reset_late()
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max", "shake": 0.0, "seed": 4602, "director": director})
	fx.warmup_batch = 0
	return fx


func _add_ship(fx: FX, world: Node3D, id: String, faction: String, at: Vector3, lean := Basis.IDENTITY, size := Vector3(12.0, 2.2, 4.4)):
	var body := Node3D.new()
	world.add_child(body)
	body.transform = Transform3D(lean, at)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "meshes": [mi], "shielded": false, "cut_on_arrival": false})
	return fx.ship(id)


func _tex(m: ShaderMaterial, uniform: String) -> Texture2D:
	return m.get_shader_parameter(uniform) as Texture2D if m != null else null


# The picture a material draws: three textures from `prefix`, the colour sheet `px` square, framed by `rect`.
func _draws(m: ShaderMaterial, prefix: String, px: int, rect: Vector4) -> bool:
	if m == null or m.get_shader_parameter("atlas_rect") != rect:
		return false
	var uniforms := {"color": "atlas", "flow": "motion", "thickness": "thickness"}
	for ch: String in CHANNELS:
		var tex := _tex(m, uniforms[ch])
		if tex == null or tex.resource_path != prefix + ch + ".png":
			return false
	return _tex(m, "atlas").get_size() == Vector2(px, px)


func _note(m: ShaderMaterial) -> String:
	var tex := _tex(m, "atlas")
	return "%s %s rect %s" % [tex.resource_path.get_file() if tex != null else "no picture",
		str(tex.get_size()) if tex != null else "", str(m.get_shader_parameter("atlas_rect")) if m != null else ""]


func _cores(fx: FX) -> void:
	_check(CORE.CORE_ATLASES.size() == CORE_ROWS.size() and CORE.CORE_ATLASES.has_all(CORE_ROWS.keys()),
		"the core table holds the five known kinds and no other (%s)" % str(CORE.CORE_ATLASES.keys()))
	for kind: String in CORE_ROWS:
		var sheet: String = CORE_ROWS[kind]
		var m := CORE._material(fx, kind)
		var normal := _tex(m, "normal_map") if bool(m.get_shader_parameter("use_normal_map")) else null
		_check(_draws(m, DEATH_VFX.DIR + sheet + "/" + sheet + "_", 4096, FULL_CELL) and bool(m.get_shader_parameter("baked_palette"))
			and (normal != null) == bool(DEATH_VFX.spec(sheet)["has_normal"]),
			"core kind %s draws the 4K Stage 2 sheet %s (%s)" % [kind, sheet, _note(m)])
	# Drawing a visiting fleet's core must not pin its sheet in the common stock, which is never dropped.
	CORE._material(fx, "death_meridian_arc_blast")   # no row above has loaded it, so a cached copy cannot hide the fault
	_check(not ATLAS_STOCK.bucket_paths(ATLAS_STOCK.COMMON_BUCKET).has(DEATH_VFX.tex_path("death_meridian_arc_blast", "color")),
		"a Meridian core drawn in a Sunward and Hullbreaker battle stays out of the common stock")
	done += 1


func _plumes() -> void:
	for faction: String in THRUST.OWN_FIELDS:
		for path: String in [THRUST.drive_fields(faction), THRUST.rcs_fields(faction)]:
			var tex := load(path) as Texture2D
			_check(path.contains(faction) and tex != null and tex.get_size() == Vector2(2048, 2048),
				"%s loads at 2048 x 2048 (%s)" % [path.get_file(), str(tex.get_size()) if tex != null else "missing"])
	_check(THRUST.OWN_FIELDS.size() == 3, "three fleets fly their own plume and thruster burst, so six sheets")
	done += 1


func _vents(fx: FX, ship) -> void:
	# The burst template every single combat vent is made from, and the copy a fleet salvo's batch draws with.
	var burst := WEAP._weapon_burst_material(fx, "vent")
	_check(_draws(burst, VENT, 4096, FULL_CELL), "a combat vent plays the whole 4K damage_vent cell (%s)" % _note(burst))
	var batch = WEAP._burst_batch(fx, "vent")
	var batched: ShaderMaterial = batch.node.material_override as ShaderMaterial if batch != null else null
	_check(_draws(batched, VENT, 4096, FULL_CELL), "a batched combat vent plays the same cell (%s)" % _note(batched))
	for band in ["small", "destroyer", "cruiser", "capital"]:
		var m := DEATH.flipbook_material(fx, "vent", band)
		_check(_draws(m, VENT, 4096, FULL_CELL), "a %s vent flipbook plays the same cell (%s)" % [band, _note(m)])
	# A real burning tick on a real hull.
	STATUS.play(fx, ship, "fire", {"p": Vector3(0.0, 1.1, 0.0), "n": Vector3.UP})
	var flame := fx.find_child("fx_tick_flame", true, false) as MeshInstance3D
	var fm := flame.material_override as ShaderMaterial if flame != null else null
	_check(_draws(fm, VENT, 4096, FULL_CELL) and is_equal_approx(float(fm.get_shader_parameter("plasma")), 1.0)
		and is_equal_approx(float(fm.get_shader_parameter("root_shift")), -DEATH.VENT_ROOT_FRAC),
		"a burning tick draws a hot damage_vent flame rooted on the plating (%s)" % _note(fm))
	# The flash and cool bursts keep their tight crop, which the pixel floors were tuned on.
	for kind: String in ["flash", "cool"]:
		for m: ShaderMaterial in [WEAP._weapon_burst_material(fx, kind), DEATH.flipbook_material(fx, kind, "small")]:
			var tex := _tex(m, "atlas")
			_check(tex != null and _draws(m, DEATH_STOCK + "small/" + kind + "_", int(tex.get_width()), BURST_CROP),
				"a %s burst keeps its small-band picture and crop (%s)" % [kind, _note(m)])
	# A round with no kit: its card shows the whole cell in the patch where the old padded picture held its gas.
	var round_body := WEAP._make_projectile_body(fx, "star", "glasswrights", "track_e")
	_check(round_body.has_meta("exhaust"), "a round with no kit carries a motor plume")
	if round_body.has_meta("exhaust"):
		var em: ShaderMaterial = round_body.get_meta("exhaust")
		var r: Vector4 = em.get_shader_parameter("atlas_rect")
		var from := Vector2(r.x, r.y) + Vector2(0.36, 0.40) * Vector2(r.z, r.w)
		var to := Vector2(r.x, r.y) + Vector2(0.64, 0.84) * Vector2(r.z, r.w)
		_check(_draws(em, VENT, 4096, r) and from.is_equal_approx(Vector2.ZERO) and to.is_equal_approx(Vector2.ONE),
			"the motor plume keeps its old patch of the card (%s, patch %s to %s)" % [_note(em), str(from), str(to)])
	await process_frame
	done += 1


# ---------------------------------------------------------------- where a gun vent's gas is drawn

# The highest and lowest row of gas in each frame of a flipbook, as shares of its cell: {alpha: [[top, bottom], ...]}, and
# "wide", how far the faint gas spreads across. Read from the PNG, since a headless run has no imported picture to ask.
func _gas_rows(path: String) -> Dictionary:
	if _gas.has(path):
		return _gas[path]
	var img := Image.new()
	var out := {}
	if img.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) != OK:
		return out
	img.convert(Image.FORMAT_RGBA8)
	var data := img.get_data()
	var cell := img.get_width() / 4
	for alpha: float in ALPHAS:
		var least := ceili(alpha * 255.0)
		var rows: Array = []
		for f in 16:
			var seen := Vector2(-1, -1)
			for down in [true, false]:
				for i in cell:
					var y: int = i if down else cell - 1 - i
					var at: int = ((f / 4 * cell + y) * cell * 4 + f % 4 * cell) * 4 + 3
					var hit := false
					for x in range(0, cell, 2):
						if data[at + x * 4] >= least:
							hit = true
							break
					if hit:
						if down: seen.x = float(y) / cell
						else: seen.y = float(y + 1) / cell
						break
			rows.append(seen)
		out[alpha] = rows
	var wide: Array = []
	for f in 16:
		var ends := Vector2(1, 0)
		for left in [true, false]:
			for i in range(0, cell, 2):
				var x: int = i if left else cell - 1 - i
				var at: int = (f / 4 * cell * cell * 4 + f % 4 * cell + x) * 4 + 3
				var hit := false
				for y in range(0, cell, 4):
					if data[at + y * cell * 16] >= ceili(ALPHAS[0] * 255.0):
						hit = true
						break
				if hit:
					if left: ends.x = float(x) / cell
					else: ends.y = float(x + 1) / cell
					break
		wide.append(maxf(ends.y - ends.x, 0.0))
	out["wide"] = wide
	_gas[path] = out
	return out


# Every live vent card as the GPU gets it, from its own node or from the salvo's one batch, first puff first.
func _vent_cards(fx: FX, batched: bool) -> Array:
	var out: Array = []
	if batched:
		var batch = fx.flip_batches.get("wburst|vent")
		for i in (batch.slots.count if batch != null and batch.ok else 0):
			var r: PackedFloat32Array = batch.slots.rows.slice(i * 20, i * 20 + 20)
			var xf := Transform3D(Vector3(r[0], r[4], r[8]), Vector3(r[1], r[5], r[9]), Vector3(r[2], r[6], r[10]), Vector3(r[3], r[7], r[11]))
			out.append({"mat": batch.node.material_override, "born": r[16], "life": r[17], "in": {"MODEL_MATRIX": Projection(xf),
				"COLOR": Vector4(r[12], r[13], r[14], r[15]), "INSTANCE_CUSTOM": Vector4(r[16], r[17], r[18], r[19])}})
	else:
		for mi: MeshInstance3D in fx.find_children("fx_weapon_vent*", "MeshInstance3D", true, false):
			if mi.visible and mi.get_meta("pic_live", false):
				var m := mi.material_override as ShaderMaterial
				out.append({"mat": m, "born": m.get_shader_parameter("born"), "life": m.get_shader_parameter("lifetime"),
					"in": {"MODEL_MATRIX": Projection(mi.global_transform)}})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["born"] < b["born"])
	return out


func _pixel(clip: Vector4) -> Vector2:
	return Vector2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5) * SCREEN


# What a camera standing at `eye` sees of a hole: the matrices, the hole's pixel, the way the jet points there on screen, how
# much of the jet's length shows, and whether it comes towards the camera.
func _view_from(eye: Transform3D, at: Vector3, out_dir: Vector3, lens: float) -> Dictionary:
	var lens_in := Projection.create_perspective(lens, SCREEN.aspect(), 0.05, 400.0)
	var hole := eye.affine_inverse() * at
	var jet := eye.basis.inverse() * out_dir
	var x := jet.x - jet.z * hole.x / hole.z
	var y := jet.y - jet.z * hole.y / hole.z
	var shown := sqrt(x * x + y * y)
	return {"in": {"VIEW_MATRIX": Projection(eye.affine_inverse()), "PROJECTION_MATRIX": lens_in},
		"hole": _pixel(lens_in * Vector4(hole.x, hole.y, hole.z, 1.0)), "shown": shown, "facing": jet.z > 0.0,
		"away": Vector2(x / shown, -y / shown) if shown > 0.0 else Vector2.ZERO}


# The same for a camera `far` from the hole, on its `from` side, with the hole at `spot` on screen.
func _view(from: Vector3, at: Vector3, out_dir: Vector3, far: float, lens: float, spot := Vector2.ZERO) -> Dictionary:
	var eye := Transform3D(Basis.looking_at(-from, Vector3.UP if absf(from.y) < 0.999 else Vector3.BACK), at)
	eye.origin = at + eye.basis * Vector3(-spot.x * far, -spot.y * far, far)
	return _view_from(eye, at, out_dir, lens)


# Where a card draws one of its own points at `share` of its life, in pixels from the hole. INF if it cannot say.
func _drawn(card: Dictionary, view: Dictionary, share: float, spot: Vector2, trouble: Array) -> Vector2:
	if not card.has("probe"):   # one for the card's whole life: a run only writes its own inputs and results
		card["probe"] = Card.new(card["mat"], {"scene_t": 0.0, "fx_px": 1.0, "fx_calm": 0.0, "fx_gain": 1.0})
	var probe: RefCounted = card["probe"]
	var inputs: Dictionary = (card["in"] as Dictionary).merged(view["in"])
	inputs["scene_t"] = float(card["born"]) + float(card["life"]) * share
	inputs["VERTEX"] = Vector3(spot.x, spot.y, 0)
	card["left"] = probe.run(inputs)   # every name the vertex step left behind
	card["left"].merge({"v_end_mix": Vector2.ONE})   # a shader with no handover only draws along the jet
	var clip: Vector4 = card["left"].get("POSITION", Vector4.ZERO)
	if not probe.trouble.is_empty():
		trouble.append(probe.trouble)
		return Vector2.INF
	return _pixel(clip) - (view["hole"] as Vector2)


# The same for the point `y` up the card's middle, counted out from the hole along the jet.
func _out(card: Dictionary, view: Dictionary, share: float, y: float, trouble: Array) -> float:
	var at := _drawn(card, view, share, Vector2(0.0, y), trouble)
	return at.dot(view["away"]) if at.is_finite() else INF


# How near the gas comes to the hole's own pixel, measured along the way the hole faces on screen, for each alpha edge over
# every frame and view: {alpha: [pixels, where]}. Below zero the gas is drawn back across the ship. "side" is the same
# for the 10 percent edge in the first view alone.
func _gaps(cards: Array, gas: Dictionary, at: Vector3, out_dir: Vector3, far: float) -> Dictionary:
	var out := {"trouble": [], "side": INF, "bake": 1.0}
	for alpha: float in ALPHAS:
		out[alpha] = [INF, "nothing seen"]
	for look: Vector2 in VIEWS:
		var from := Vector3.BACK.rotated(Vector3.RIGHT, -deg_to_rad(look.y)).rotated(Vector3.UP, deg_to_rad(look.x))
		var view := _view(from, at, out_dir, far, LENS)
		for c in [0, cards.size() - 1]:   # the widest puff stands on the hole, and the last is stretched the most
			var rect: Vector4 = cards[c]["mat"].get_shader_parameter("atlas_rect")
			for f in CARD_FRAMES:
				for alpha: float in ALPHAS:
					var rows: Vector2 = gas[alpha][f]
					if rows.x < 0.0:
						continue
					# A vent is drawn upside down, so its cell's top row is the card's gun end. These views look straight at the
					# hole, so the jet points the way the hole faces and the other end of the gas is always further out.
					var y := clampf((rows.x - rect.y) / rect.w, 0.0, 1.0) - 0.5
					var gap := _out(cards[c], view, f / 15.0, y, out["trouble"])
					var bake: float = cards[c]["left"]["v_end_mix"].x
					if view["shown"] >= ALL_JET:
						out["bake"] = minf(out["bake"], bake)
					elif bake < 1.0:
						gap = minf(gap, _end_edge(cards[c], view, f / 15.0, out["trouble"]))
					if gap < out[alpha][0]:
						out[alpha] = [gap, "puff %d frame %d, seen from %d degrees round and %d up" % [c + 1, f, look.x, look.y]]
					if look == VIEWS[0] and alpha == ALPHAS[0]:
						out["side"] = minf(out["side"], gap)
	return out


# The rule behind it, for any frame: the line VENT_SEAT back from the card's middle, which no gas is ever behind, is never
# drawn behind the hole, and neither is the card's far end. Seen from all over the sphere and from close round the jet,
# through both lenses, with the hole in the middle of the screen and out near its edges. A jet seen from its end counts on
# its own. Returns [least pixels, where, how many places were measured, least pixels end on, how many of those, how many
# places with a good view of the jet drew any of the end view].
func _seat_over_sphere(cards: Array, at: Vector3, out_dir: Vector3, trouble: Array) -> Array:
	var least := [INF, "nothing seen", 0, INF, 0, 0]
	var froms: Array[Vector3] = []
	for i in DIRECTIONS:
		var y := 1.0 - 2.0 * (i + 0.5) / DIRECTIONS
		var turn := i * PI * (1.0 + sqrt(5.0))
		froms.append(Vector3(cos(turn) * sqrt(1.0 - y * y), y, sin(turn) * sqrt(1.0 - y * y)))
	var side := out_dir.cross(Vector3.RIGHT if absf(out_dir.x) < 0.9 else Vector3.UP).normalized()
	for off: float in RING:
		for k in 4:
			froms.append(out_dir.rotated(side.rotated(out_dir, k * TAU / 4.0 + off), deg_to_rad(off)).normalized())
	for i in froms.size():
		for lens in [LENS, BATTLE_LENS]:
			# A hole off the middle of the screen only fits the wide lens. Each direction takes one of those spots in turn.
			var spot: Vector2 = SPOTS[1 + i % (SPOTS.size() - 1)] if lens == BATTLE_LENS and i % 2 == 1 else SPOTS[0]
			var far: float = 26.0 if i % 4 < 3 else 170.0
			var view := _view(froms[i], at, out_dir, far, lens, spot)
			# Puffs flying away from the camera show less of the jet than the hole does, by a quarter at the most.
			var end_on: bool = view["shown"] * (1.0 if view["facing"] else 0.7) < END_ON
			for c in [0, cards.size() - 1]:
				for share in [0.0, 0.5, 1.0]:
					# Off the middle of the screen a jet drawn the wrong way swings its far end behind the hole, not its seat.
					for y: float in ([-WEAP.VENT_SEAT] if spot == Vector2.ZERO else [-WEAP.VENT_SEAT, 0.5]):
						var gap := _out(cards[c], view, share, y, trouble)
						if cards[c]["left"]["v_end_mix"].x < 1.0:
							gap = minf(gap, _end_edge(cards[c], view, share, trouble))
							least[5] += int(view["shown"] * (1.0 if view["facing"] else 0.7) >= ALL_JET)
						least[2] += 1
						if end_on:
							least[3] = minf(least[3], gap * far / 26.0)
							least[4] += 1
						elif gap < least[0]:
							least[0] = gap
							least[1] = "puff %d at %.1f of its life, %s end, from %s, lens %d, camera %d, hole at %s" % [c + 1, share,
								"near" if y < 0.0 else "far", froms[i], lens, far, spot]
	return least


# Codex on PR 4608, twice. Round 1: a straight gauss shot's exit plume was drawn 72 px back across the hull at camera 26,
# since the full cell's gas reaches nearer its edge than the old crop's and the card was stretched about its middle.
# Round 2: a slanted shot still crossed, since the puffs drifted along the shot while the card stood on the exit's normal.
# A deck tube does the same: its round leaves about 70 degrees off the hatch's normal. Round 3: looking nearly down the jet
# the camera sees none of the drift that had kept the gas clear, so now the card clears the hole by itself.
func _gun_vents(world: Node3D, cam: Camera3D) -> void:
	var fx := _new_fx(world, cam, true)
	var ship = _add_ship(fx, world, "gauss", "sunward", Vector3.ZERO)
	var slant := Vector3(0.866025, 0.0, 0.5)
	var deck := {"p": Vector3(0.0, 1.1, 0.0), "n": Vector3.UP}
	var round_way := WEAP._launch_dir(deck["n"], deck["p"], Vector3(-40.0, 0.0, 0.0))   # out under the (-90, 45) view
	var gauss := func(from: Vector3, way: Vector3) -> Dictionary:
		var shot := {"p": from, "n": Vector3(0.0, 0.0, -1.0)}
		WEAP._gauss_punch(fx, ship, shot, fx.now - 0.2, way, Color(1.0, 0.7, 0.3), 1.0, 3)
		fx._run_later()
		return shot.get("exit", {})
	var shots := {
		"a straight gauss exit": func() -> Dictionary: return gauss.call(Vector3(0.0, 0.0, -2.2), Vector3(0.0, 0.0, 1.0)),
		"a slanted gauss exit": func() -> Dictionary: return gauss.call(Vector3(-3.81051, 0.0, -2.2), slant),
		"a deck tube's hatch": func() -> Dictionary:
			WEAP._torp_hatch_fx(fx, deck["p"], deck["n"], round_way, fx.now - 0.1, 1.0, "meridian", ship)
			fx._run_later()
			return deck,
	}
	var gas := {}
	var ways := 0
	for shot_name: String in shots:
		for batched in [false, true]:
			var how: String = shot_name + (", in a salvo's batch" if batched else ", on its own")
			# A card's settings may be kept between uses, so the second round out of the pool is the one measured.
			for pass_i in 2:
				_salvo(fx, batched)
				var hole: Dictionary = shots[shot_name].call()
				var cards := _vent_cards(fx, batched)
				if pass_i == 1:
					var found: bool = cards.size() == 4 and hole.has("p") \
						and (hole["n"] as Vector3).is_equal_approx(deck["n"] if hole == deck else Vector3(0.0, 0.0, 1.0))
					_check(found, "%s: four puffs stand on the hole (%d)" % [how, cards.size()])
					if found:
						if gas.is_empty():
							gas = _gas_rows(_tex(cards[0]["mat"], "atlas").resource_path)
							var top := 1.0
							for f in CARD_FRAMES:
								top = minf(top, gas[ALPHAS[0]][f].x if gas[ALPHAS[0]][f].x >= 0.0 else 1.0)
							_check(WEAP.VENT_SEAT >= 0.5 - top and WEAP.VENT_SEAT <= 0.5 - top + 0.01,
								"VENT_SEAT is where the picture's gas ends, and no further (%.4f, the gas %.4f)" % [WEAP.VENT_SEAT, 0.5 - top])
						for far in [26.0, 170.0]:
							var gaps := _gaps(cards, gas, hole["p"], hole["n"], far)
							for alpha: float in ALPHAS:
								_check(gaps["trouble"].is_empty() and gaps[alpha][0] >= 0.0 and gaps[alpha][0] < INF,
									"%s: at camera %d the %d%% edge of the gas stays off the hull (nearest %.1f px out, %s)%s" % [
										how, far, roundi(alpha * 100.0), gaps[alpha][0], gaps[alpha][1], "".join(gaps["trouble"].slice(0, 1))])
								ways += 1
							_check(gaps["bake"] == 1.0, "%s: at camera %d every view that shows the jet draws the picture along it and nothing else (%.6f)" % [
								how, far, gaps["bake"]])
							_check(gaps["side"] <= HOLD * 26.0 / far, "%s: side on at camera %d the plume starts at its hole (%.1f px out)" % [
								how, far, gaps["side"]])
						var trouble: Array = []
						var least := _seat_over_sphere(cards, hole["p"], hole["n"], trouble)
						_check(trouble.is_empty() and least[0] >= -0.01 and least[2] == (DIRECTIONS + RING.size() * 4) * 15,
							"%s: from %d places all over the sphere no gas can be behind its hole (nearest %.2f px out: %s)" % [
								how, least[2] - least[4], least[0], least[1]])
						_check(least[4] >= 36 and least[4] <= 200 and least[3] >= -END_SPILL,
							"%s: seen from its end (%d places) it reaches no further back than half its own cloud (%.1f px)" % [
								how, least[4], least[3]])
						_check(least[5] == 0, "%s: with a good view of the jet it is all drawn along it, from everywhere (%d places are not)" % [how, least[5]])
				_salvo(fx, false)
				for i in 90:
					fx.step(1.0 / 60.0)
	_check(ways == 24, "both edges were measured for every shot, both ways of drawing it and both cameras (%d)" % ways)
	fx.release(false)
	fx.free()
	await process_frame
	done += 1


# Codex on PR 4608, round 4: with the camera still, the first puff of a gauss vent seen nearly from its end jumped 153 px
# across its hole in one frame. Under a cutoff the card was turned to straight up, and the puff crossed that cutoff alone.
# So all four puffs are followed frame by frame from Codex's own camera, and then the camera is walked past the jet's end.
# The Compatibility renderer's version of the shader has the same vertex step, so there only the end view itself is run.
func _end_on(world: Node3D, cam: Camera3D, compat: bool) -> void:
	var fx := _new_fx(world, cam, true)
	fx.compat = compat   # before its first vent, so its shaders are built for that renderer
	var lean := Basis(Vector3.RIGHT, deg_to_rad(-11.0))
	var ship = _add_ship(fx, world, "leaning", "sunward", Vector3.ZERO, lean)
	var hatch := {"p": lean * Vector3(0.0, 1.1, 0.0), "n": lean * Vector3.UP}
	var shots := {   # how it is fired, which way, where the game's camera stands still, and which pose looks at its very end
		"a gauss exit": [func() -> Dictionary:
			var shot := {"p": lean * Vector3(0.0, 0.0, -2.2), "n": lean * Vector3.FORWARD}
			WEAP._gauss_punch(fx, ship, shot, fx.now - 0.2, lean * Vector3.BACK, Color(1.0, 0.7, 0.3), 1.0, 3)
			fx._run_later()
			return shot.get("exit", {}), lean * Vector3.BACK, [-PI / 2.0, deg_to_rad(77.0), 26.0, Vector3(0.0, 0.0, 3.39457)],
			[-PI / 2.0, deg_to_rad(77.0), Vector3(0.0, 0.0, 4.755472), 1.343902444]],
		"a deck hatch": [func() -> Dictionary:
			WEAP._torp_hatch_fx(fx, hatch["p"], hatch["n"], lean * Vector3(-0.9, 0.3, 0.0), fx.now - 0.1, 1.0, "meridian", ship)
			fx._run_later()
			return hatch, hatch["n"], [PI / 2.0, deg_to_rad(11.0) - 0.0098, 26.0, hatch["p"]],
			[PI / 2.0, deg_to_rad(11.0), hatch["p"], deg_to_rad(11.0)]],
	}
	var rig := RIG.new()
	for shot_name: String in (["a gauss exit"] if compat else shots.keys()):
		for batched in [false, true]:
			var how: String = shot_name + (", in a salvo's batch" if batched else ", on its own") + (", Compatibility" if compat else "")
			_salvo(fx, batched)
			(shots[shot_name][0] as Callable).call()
			for i in 90:   # the round after this one comes out of the pool, as in a real battle
				fx.step(STEP)
			_salvo(fx, batched)
			var hole: Dictionary = (shots[shot_name][0] as Callable).call()
			var cards := _vent_cards(fx, batched)
			var jet: Vector3 = shots[shot_name][1]
			var found: bool = cards.size() == 4 and hole.has("p") and (hole["n"] as Vector3).is_equal_approx(jet) \
				and cards[0]["mat"].shader.code.contains("#define COMPAT\n") == compat
			_check(found, "%s: four puffs stand on a leaning hull (%d)" % [how, cards.size()])
			if found and not compat:
				for lens: float in [BATTLE_LENS, LENS]:
					rig.callv("_set_pose", shots[shot_name][2])
					_still_camera("%s, lens %d" % [how, lens], cards, _view_from(rig.transform, hole["p"], jet, lens))
					var views: Array = []
					var end: Array = shots[shot_name][3]
					for pitch: float in [end[1] - ORBIT, end[1] + ORBIT, end[3]]:
						rig.callv("_set_pose", [end[0], pitch, 26.0, end[2]])
						views.append(_view_from(rig.transform, hole["p"], jet, lens))
					_over_the_end("%s, lens %d" % [how, lens], cards, views)
				_past_the_end(how, cards, hole["p"], jet)
			if found:
				_round_end_on(how, cards, hole["p"], jet)
				if shot_name == "a gauss exit":   # a hatch's card has the same shader and pictures
					_art_at_the_end(how, cards[0])
			_salvo(fx, false)
			for i in 90:
				fx.step(STEP)
	for batched in ([] if compat else [false, true]):
		_no_end_view(fx, batched, lean * Vector3.BACK)
	rig.free()
	fx.release(false)
	fx.free()
	await process_frame
	done += 1


# Only a stretched gun vent has an end view. An unstretched vent, the exhaust's stretched card and every other burst draw
# their picture along the jet alone, from the end too.
func _no_end_view(fx: FX, batched: bool, jet: Vector3) -> void:
	_salvo(fx, batched)
	WEAP._burst(fx, Vector3.ZERO, jet, fx.now, 2.0, "vent", 0.5, Color.WHITE)
	fx._run_later()
	var cards := _vent_cards(fx, batched)
	_salvo(fx, false)
	var plain := cards.size()
	if not batched:
		for mat: ShaderMaterial in [WEAP._weapon_burst_material(fx, "flash"), WEAP._weapon_burst_material(fx, "cool"),
				WEAP._weapon_gas_material(fx, "muzzle")]:
			mat.set_shader_parameter("directional", 1.0)
			mat.set_shader_parameter("aspect", 3.0)   # as the exhaust plume draws them
			mat.set_shader_parameter("tear_normal", jet)
			cards.append({"mat": mat, "born": 0.0, "life": 1.0, "in": {"MODEL_MATRIX": Projection(Transform3D.IDENTITY)}})
	var trouble: Array = []
	var least := 1.0
	for card: Dictionary in cards:
		for off: float in [0.0, 0.005, 0.05, 1.0]:
			_drawn(card, _view(jet.rotated(Vector3.UP, off), Vector3.ZERO, jet, 26.0, LENS), 0.5, Vector2.ZERO, trouble)
			least = minf(least, card["left"]["v_end_mix"].x)
	_check(trouble.is_empty() and plain == 1 and cards.size() == (1 if batched else 4) and least == 1.0,
		"%s: every other card draws along its jet alone, from its end too (%d looked at, %.6f)" % ["batched" if batched else "single", cards.size(), least])


# The plume's whole life at 60 frames a second under a camera that never moves.
func _still_camera(how: String, cards: Array, view: Dictionary) -> void:
	var trouble: Array = []
	var seen := 0
	var points := 1.0   # 1 when every puff points along the jet, -1 when one has flipped
	var back := INF
	var move := 0.0
	var first := PackedStringArray()
	for c in cards.size():
		var card: Dictionary = cards[c]
		var before := Vector2.INF
		for i in 60:
			var share: float = (cards[0]["born"] + i * STEP - card["born"]) / card["life"]
			if share < 0.0 or share >= 1.0:
				continue
			var middle := _gas_at(card, view, share, trouble)
			points = minf(points, (card["along"] as Vector2).normalized().dot(view["away"]))
			back = minf(back, middle.dot(view["away"]))
			if before.is_finite():
				move = maxf(move, middle.distance_to(before))
			before = middle
			seen += 1
			if c == 0:
				first.append("%.1f" % middle.dot(view["away"]))
	print("  %s: the middle of the first puff's gas, frame by frame, in px out from the hole: %s" % [how, " ".join(first)])
	_check(trouble.is_empty() and seen >= 50 and view["shown"] > 0.005 and view["shown"] < 0.01 and points > 0.999,
		"%s: no puff ever flips under a still camera (%d puff frames, %.4f of the jet shows, pointing %.4f)" % [
			how, seen, view["shown"], points])
	_check(back >= 0.0 and move <= STEP_PX, "%s: every puff's gas stays on its side of the hole (%.1f px out) and moves %.2f px a frame at most" % [
		how, back, move])


# The camera at random turns round the jet's end, from dead on out to POLE's widest, then walked across it and just past it.
# Every other place takes the battle's wide lens. Speeds are given as the long lens would show them.
func _past_the_end(how: String, cards: Array, at: Vector3, jet: Vector3) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4602
	var trouble: Array = []
	var side := jet.cross(Vector3.RIGHT).normalized()
	var over := side.cross(jet)
	var look := func(off: Vector2, lens: float) -> Dictionary:   # off: how far the camera leans off the jet, sideways and over
		var from := (jet * sqrt(1.0 - off.length_squared()) + side * off.x + over * off.y).normalized()
		return _view_from(Transform3D(Basis.looking_at(-from, side), at + from * 26.0), at, jet, lens)
	var wider := tan(deg_to_rad(BATTLE_LENS * 0.5)) / tan(deg_to_rad(LENS * 0.5))
	var points := 1.0
	var dead_on := 0.0
	var worst := [0.0, ""]
	var views := 0
	for shown: float in POLE:
		for k in 8:
			var view: Dictionary = look.call(Vector2.from_angle((k + rng.randf()) * TAU / 8.0) * shown, LENS if k % 2 else BATTLE_LENS)
			for card: Dictionary in cards:
				var share := rng.randi_range(0, 19) / 20.0
				var middle := _gas_at(card, view, share, trouble)
				views += 1
				if shown == 0.0:
					dead_on = maxf(dead_on, middle.length())
					continue
				points = minf(points, (card["along"] as Vector2).normalized().dot(view["away"]))
				# It slides off the hole no faster than the jet turns.
				var rate := middle.length() / rad_to_deg(asin(shown)) * (1.0 if k % 2 else wider)
				if rate > worst[0]:
					worst = [rate, "puff %d with %.4f of the jet showing" % [cards.find(card) + 1, shown]]
	_check(trouble.is_empty() and views == POLE.size() * 32 and points > 0.999,
		"%s: from %d places round the jet's end all four puffs point the way it flies (%.5f)" % [how, views, points])
	_check(dead_on <= 0.05, "%s: dead on, every puff's gas sits on its hole (%.3f px off)" % [how, dead_on])
	var leaps := 0
	for i in POLE.size():
		var miss: float = POLE[i]
		var way := Vector2.from_angle(rng.randf() * TAU)
		var share := i / 15.0 if i < 4 else rng.randi_range(0, 19) / 20.0   # cells 0 to 3 hold their gas off the middle
		var before: Array = []
		var was := 0.0
		for deg: float in [-9.0, -5.0, -2.5, -1.2, -0.5, -0.1, -0.01, 0.01, 0.1, 0.5, 1.2, 2.5, 5.0, 9.0]:
			var view: Dictionary = look.call(way * sin(deg_to_rad(deg)) + way.orthogonal() * miss, LENS if i % 2 else BATTLE_LENS)
			for c in cards.size():
				var middle := _gas_at(cards[c], view, share, trouble)
				if before.size() == 4:
					var rate: float = middle.distance_to(before[c]) / (deg - was) * (1.0 if i % 2 else wider)
					leaps += 1
					if rate > worst[0]:
						worst = [rate, "puff %d walking %.4f past the end, at %.2f degrees" % [c + 1, miss, deg]]
					before[c] = middle
				else:
					before.append(middle)
			was = deg
	_check(trouble.is_empty() and leaps == POLE.size() * 13 * 4 and worst[0] <= TURN_PX,
		"%s: no gas leaps as the camera passes the jet's end (%d moves, at most %.1f px a degree: %s)" % [how, leaps, worst[0], worst[1]])


# Codex on PR 4608, round 5: the first cells hold their gas off the middle of the card, so one orbit step across the end
# turned the card round under a middle that hardly moved, and threw the gas itself 26 px across the hole. The same card also
# turned round between two cells with the camera still. `views` are half a step before the end, half a step after, and dead on.
func _over_the_end(how: String, cards: Array, views: Array) -> void:
	var trouble: Array = []
	var most := [0.0, 0.0]   # of the first puff, and of any
	var turned := -1.0
	for c in cards.size():
		var card: Dictionary = cards[c]
		for f in CARD_FRAMES:
			var share := f / 15.0
			var before := _gas_at(card, views[0], share, trouble)
			var way: Vector2 = card["along"]
			for later: float in [share, minf(share + STEP / card["life"], 0.999)]:   # held, and one frame on
				var move := _gas_at(card, views[1], later, trouble).distance_to(before)
				most[1] = maxf(most[1], move)
				if c == 0:
					most[0] = maxf(most[0], move)
			turned = maxf(turned, way.normalized().dot((card["along"] as Vector2).normalized()))
	var zoom := 1.0 if how.ends_with(str(int(LENS))) else tan(deg_to_rad(LENS * 0.5)) / tan(deg_to_rad(BATTLE_LENS * 0.5))
	_check(trouble.is_empty() and turned < -0.999 and most[0] <= ORBIT_PX[0] * zoom and most[1] <= ORBIT_PX[1] * zoom,
		"%s: one orbit step over the end turns every card round (%.3f), and in any cell the first puff's gas moves %.2f px and no puff's more than %.2f%s" % [
			how, turned, most[0], most[1], "".join(trouble.slice(0, 1))])
	var move := 0.0
	var off := 0.0
	for card: Dictionary in cards:
		var before := Vector2.INF
		for i in 11:   # cells 0 to 5, half a cell at a time
			var middle := _gas_at(card, views[2], i / 30.0, trouble)
			if before.is_finite():
				move = maxf(move, middle.distance_to(before))
			off = maxf(off, middle.length())
			before = middle
	_check(trouble.is_empty() and move <= 0.1 and off <= 0.1,
		"%s: held on the end, the first cells' gas rests on the hole (%.3f px off, moves %.3f px)" % [how, off, move])


# From the end a card has to draw the same thing at every pixel whichever way it is turned, whatever it holds along its jet
# there. So the camera steps right round the jet's end, a hair off it, and the live lines are run at the same pixels each time.
# Then the end view has to be as bright as the picture it stands in for, and mix with it plainly.
func _round_end_on(how: String, cards: Array, at: Vector3, jet: Vector3) -> void:
	var trouble: Array = []
	var card: Dictionary = cards[0]
	var side := jet.cross(Vector3.RIGHT).normalized()
	var turns := []
	for k in 8:
		var view := _view((jet + side.rotated(jet, k * TAU / 8.0) * 0.0001).normalized(), at, jet, 26.0, LENS)
		var middle := _drawn(card, view, 0.5, Vector2.ZERO, trouble)
		var turn := {}
		for corner: Vector2 in [Vector2(0.5, 0.0), Vector2(0.0, 0.5)]:
			var drawn := (_drawn(card, view, 0.5, corner, trouble) - middle) * 2.0
			turn[corner] = [drawn, (card["left"]["card_spot"] as Vector2) * 2.0]
		turn["end"] = card["left"]["v_end_mix"]
		turns.append(turn)
	var wide: Vector2 = turns[0][Vector2(0.5, 0.0)][0]
	var tall: Vector2 = turns[0][Vector2(0.0, 0.5)][0]
	var folded := tall.length() / wide.length() * 0.6
	var flips := -1.0
	for k in 4:
		flips = maxf(flips, (turns[k][Vector2(0.0, 0.5)][0] as Vector2).normalized().dot((turns[k + 4][Vector2(0.0, 0.5)][0] as Vector2).normalized()))
	var rng := RandomNumberGenerator.new()
	rng.seed = 4602
	var uneven := 0.0
	var most := 0.0   # of the picture drawn along the jet
	var light := Vector2(INF, 0.0)
	var spread := []
	for f in CARD_FRAMES:
		for r: float in [0.0, 0.04, 0.08, 0.12]:
			var pixel := Vector2.from_angle(f + r * 40.0) * r * wide.length() / 0.6
			var first := []
			for turn: Dictionary in turns:
				var x: Array = turn[Vector2(0.5, 0.0)]
				var y: Array = turn[Vector2(0.0, 0.5)]
				var local := Vector2(pixel.dot(x[0]) / x[0].length_squared(), pixel.dot(y[0]) / y[0].length_squared())
				var left := _mixed(card, f / 15.0, turn["end"], x[1] * local.x + y[1] * local.y, {
					"UV": Vector2(0.5 + local.x, 0.5 - local.y), "gas": Vector4(rng.randf(), rng.randf(), rng.randf(), rng.randf()),
					"thick": Vector3(rng.randf(), rng.randf(), rng.randf()),
					"normal": Vector3(rng.randfn(), rng.randfn(), 1.0).normalized()}, trouble)
				most = maxf(most, (turn["end"] as Vector2).x)
				var seen := [left["gas"], left["thick"], left["normal"]]
				if first.is_empty():
					first = seen
				for part in 3:   # by how much of it shows
					uneven = maxf(uneven, (seen[part] - first[part]).length() * (1.0 if part == 0 else first[0].w))
		var end_gas := _end_gas(card, f / 15.0, trouble)
		spread.append(sqrt(end_gas.w))
		var ratio: float = end_gas.z / (_bake_gas(card, f / 15.0).z * 0.6 * folded)
		light = Vector2(minf(light.x, ratio), maxf(light.y, ratio))
	var scale: float = turns[0][Vector2(0.5, 0.0)][1].length() / 0.6 / turns[0]["end"].y   # the card as drawn, by the size it was told
	_check(trouble.is_empty() and most == 0.0 and flips < -0.999 and uneven <= 0.01 and absf(scale - 1.0) <= 0.001,
		"%s: seen from its end every cell draws the same at every pixel, however its card is turned (8 turns, %.3f, at %.3f of its size, %.6f of the picture along the jet, uneven by %.6f)%s" % [
			how, flips, scale, most, uneven, "".join(trouble.slice(0, 1))])
	_check(spread[0] <= SPREAD[0] and spread.max() <= SPREAD[1], "%s: the end view's gas is gathered on its hole (spread %.3f in the first cell, %.3f at most)" % [
		how, spread[0], spread.max()])
	_check(light.x >= 0.8 and light.y <= 1.2, "%s: the end view is as bright as each cell drawn along its jet (%.2f to %.2f)" % [how, light.x, light.y])
	var wrong := 0.0
	var size: float = card["left"]["v_end_mix"].y
	for i in 40:
		var spot := Vector2(rng.randf_range(-0.15, 0.15), rng.randf_range(-0.15, 0.15)) * size
		var age := rng.randf()
		var along := {"gas": Vector4(0.3, 0.3, 0.3, rng.randf()), "thick": Vector3(rng.randf(), rng.randf(), rng.randf()), "normal": Vector3(0.6, 0.0, 0.8)}
		var much := rng.randf_range(0.01, 0.99)
		var end := _mixed(card, age, Vector2(0.0, size), spot, along, trouble)
		var of_end := [end["gas"].w, end["thick"] * end["gas"].w]
		var both := _mixed(card, age, Vector2(much, size), spot, along, trouble)
		wrong = maxf(wrong, absf(both["gas"].w - lerpf(of_end[0], along["gas"].w, much)))
		wrong = maxf(wrong, (both["thick"] * both["gas"].w - (of_end[1] as Vector3).lerp(along["thick"] * along["gas"].w, much)).length())
	_check(trouble.is_empty() and wrong <= 0.001, "%s: between the two the gas is a plain mix of both (off by %.6f)" % [how, wrong])


# RULEBOOK 6.9a, and Codex on PR 4608, round 6: what shows from the end has to be the authored picture, never a disc drawn by
# code. So the art is changed under the live lines. A picture with no gas in it leaves nothing at all on screen, and a change to
# the gas, its thickness, its shading or its flow shows, at every age.
func _art_at_the_end(how: String, card: Dictionary, first_cell := 0.0) -> void:
	var trouble: Array = []
	var end := Vector2(0.0, card["left"]["v_end_mix"].y)
	var thick: Dictionary = _art(card)["thickness"]
	var swaps := {"no gas": {"atlas": {"flat": Vector4.ZERO}}, "all gas": {"atlas": {"flat": Vector4.ONE}},
		"no thickness": {"thickness": {"flat": Vector4.ZERO}}, "thickness turned over": {"thickness": thick.merged({"negative": true})},
		"no flow": {"motion": {"flat": Vector4.ONE * 0.5}}}
	var empty := 0.0
	var solid := INF
	var least := {}   # how much each swap changes what is drawn, at the age where it shows least
	for f: float in [0.5, 2.5, 4.5, 7.5, 10.5, 13.5].filter(func(cell: float) -> bool: return cell >= first_cell):
		var change := {}
		var drawn := 0.0
		for i in 12:
			var spot := Vector2.from_angle(i * 2.4) * 0.1 * sqrt((i + 0.5) / 12.0) * end.y
			var own := _mixed(card, f / 15.0, end, spot, {}, trouble)
			var was := [own["gas"], own["thick"], own["normal"]]
			drawn += was[0].w / 12.0
			for swap: String in swaps:
				var now := _mixed(card, f / 15.0, end, spot, {}, trouble, swaps[swap])
				var by := 0.0
				match swap:
					"no thickness": by = (now["thick"] - was[1]).length()
					"thickness turned over": by = Vector2(now["normal"].x - was[2].x, now["normal"].y - was[2].y).length()
					_: by = absf(now["gas"].w - was[0].w)
				change[swap] = change.get(swap, 0.0) + by / 12.0
				if swap == "no gas":
					empty = maxf(empty, now["gas"].w)
		solid = minf(solid, drawn)
		for swap: String in swaps:
			least[swap] = minf(least.get(swap, INF), change[swap])
	_check(trouble.is_empty() and empty == 0.0 and solid >= 0.1,
		"%s: from the end an empty picture draws nothing (%.6f, its own at least %.2f)%s" % [how, empty, solid, "".join(trouble.slice(0, 1))])
	var beyond := 0.0
	for f: float in [0.0, 0.5, 7.5, 13.5]:   # out to the card's corners, past every edge of the cell
		for i in 12:
			beyond = maxf(beyond, _mixed(card, f / 15.0, end, Vector2.from_angle(i * TAU / 12.0) * (0.2 if i % 2 else 0.345) * end.y, {}, trouble)["gas"].w)
	var strays: int = _handovers[card["mat"].shader].strays
	_check(trouble.is_empty() and beyond <= 0.001 and strays == 0,
		"%s: the end view keeps to its own cell and fades out inside its card (%.4f past it, %d reads elsewhere)" % [how, beyond, strays])
	var lit := 1.0   # a lump of gas, thickest in the middle, has to be lit as one: every side of it faces outwards
	for i in 12:
		var out := Vector2.from_angle(i * TAU / 12.0)
		var normal: Vector3 = _mixed(card, 5.5 / 15.0, end, out * 0.08 * end.y, {}, trouble,
			{"atlas": {"flat": Vector4.ONE}, "motion": {"flat": Vector4.ONE * 0.5}, "thickness": {"lump": true}})["normal"]
		lit = minf(lit, Vector2(normal.x, normal.y).dot(out))
	_check(trouble.is_empty() and lit >= 0.005, "%s: from the end a round lump of gas is lit as one (its sides face outwards by %.3f)" % [how, lit])
	var told := PackedStringArray()
	for swap: String in swaps:
		told.append("%s %.3f" % [swap, least[swap]])
	_check(least.values().min() >= ART_SHOWS, "%s: from the end every change to the art shows, at every age (%s)" % [how, ", ".join(told)])


# ---------------------------------------------------------------- where the gas lies in a card

# The three pictures a card's shader reads.
func _art(card: Dictionary) -> Dictionary:
	if not card.has("art"):
		card["art"] = {}
		for uniform: String in ["atlas", "motion", "thickness"]:
			card["art"][uniform] = _bytes(_tex(card["mat"], uniform).resource_path)
	return card["art"]


# The live shader lines that draw a card's end view and mix it in, run at one pixel on the real art. `much` is what the vertex
# step left in v_end_mix, `spot` the pixel's place on the screen plane from the card's middle (card_spot), `along` what the card
# draws there along its jet, `swap` any picture to read in place of the card's own. Returns every name the lines left behind.
func _mixed(card: Dictionary, age: float, much: Vector2, spot: Vector2, along: Dictionary, trouble: Array, swap := {}) -> Dictionary:
	var shader: Shader = (card["mat"] as ShaderMaterial).shader
	if not _handovers.has(shader):
		var made := Lines.new(card["mat"], {})
		var code := RegEx.create_from_string("//[^\\n]*").sub(shader.code, "", true)
		var from := code.find("if (v_end_mix.x < 1.0) {")
		made._body = VERTEX._tokens(code.substr(from, code.find("\n\t}", from) + 3 - from) if from >= 0 else "")
		if from < 0:
			made.trouble = "the shader never hands over to an end view"
		_handovers[shader] = made
	var probe: RefCounted = _handovers[shader]
	var frame := minf(age, 1.0) * 15.0
	var inputs := {"card_spot": spot, "v_end_mix": much, "frame": frame, "pic": Vector2(0.5, 0.5), "a": floorf(frame), "b": minf(floorf(frame) + 1.0, 15.0),
		"blend": frame - floorf(frame), "e": Vector2(1.0 / 2048.0, 0.0), "UV": Vector2(0.5, 0.5), "gas": Vector4(0.3, 0.3, 0.3, 0.0),
		"thick": Vector3(0.3, 0.5, 0.3), "normal": Vector3(0.6, 0.0, 0.8)}
	inputs.merge(_art(card))
	inputs.merge(along, true)
	inputs.merge(swap, true)
	var left: Dictionary = probe.run(inputs)
	if not probe.trouble.is_empty():
		trouble.append(probe.trouble)
	return left


# The end view's middle, its whole light and its mean square spread, in card sizes on screen: (x, y, light, spread). It changes
# smoothly, so it is added up once a cell and read off between.
func _end_gas(card: Dictionary, age: float, trouble: Array) -> Vector4:
	var on := clampf(age, 0.0, 1.0) * 15.0
	return _end_added_up(card, floori(on), trouble).lerp(_end_added_up(card, ceili(on), trouble), on - floorf(on))


# What a card's end view hangs on: the lines that draw it and the pictures they read. Cards that share both share one answer, so
# the slow sums run once, and a change to one way of drawing alone still gets sums of its own.
func _end_key(card: Dictionary) -> String:
	if not card.has("end_key"):
		var code: String = (card["mat"] as ShaderMaterial).shader.code
		var from := code.find("if (v_end_mix.x < 1.0) {")
		var cell := code.find("vec2 cell_uv(")
		card["end_key"] = "%s|%s|%s" % [code.substr(from, code.find("\n\t}", from) - from) if from >= 0 else "none",
			code.substr(cell, code.find("\n}", cell) - cell), _tex(card["mat"], "atlas").resource_path]
	return card["end_key"]


func _end_added_up(card: Dictionary, cell: int, trouble: Array) -> Vector4:
	var at := [_end_key(card), cell]
	if not _ends.has(at):
		var sum := Vector4.ZERO
		for i in 12:
			for j in 12:
				var spot := (Vector2(i, j) - Vector2(5.5, 5.5)) * 0.03
				var alpha: float = _mixed(card, cell / 15.0, Vector2(0.0, 2.0), spot * 2.0, {}, trouble)["gas"].w
				sum += Vector4(spot.x, spot.y, 1.0, spot.length_squared()) * alpha
		_ends[at] = Vector4(sum.x / maxf(sum.z, 0.0001), sum.y / maxf(sum.z, 0.0001), sum.z * 0.03 * 0.03, sum.w / maxf(sum.z, 0.0001))
	return _ends[at]


# The bake's: the middle of its gas from the middle of the card, as shares of the card, and its mean alpha. Read from the
# colour and flow pictures and blended between two cells as the shader does.
func _bake_gas(card: Dictionary, age: float) -> Vector3:
	var path: String = _tex(card["mat"], "atlas").resource_path
	var at := [path, roundi(age * 10000.0)]
	if not _bakes.has(at):
		var colour := _bytes(path)
		var flow := _bytes(path.replace("_color.", "_flow."))
		var frame := minf(age, 1.0) * 15.0
		var a := floori(frame)
		var b := mini(a + 1, 15)
		var on := frame - a
		var sum := Vector3.ZERO
		for i in 40:
			for j in 40:
				var uv := (Vector2(i, j) + Vector2(0.5, 0.5)) / 40.0
				var fa := Vector2(_sample(flow, a, uv, 0), _sample(flow, a, uv, 1)) - Vector2(0.5, 0.5)
				var fb := Vector2(_sample(flow, b, uv, 2), _sample(flow, b, uv, 3)) - Vector2(0.5, 0.5)
				var alpha := lerpf(_sample(colour, a, uv - fa * 0.25 * on, 3), _sample(colour, b, uv - fb * 0.25 * (1.0 - on), 3), on)
				sum += Vector3(uv.x - 0.5, uv.y - 0.5, 1.0) * alpha
		_bakes[at] = Vector3(sum.x / maxf(sum.z, 0.0001), sum.y / maxf(sum.z, 0.0001), sum.z / 1600.0)
	return _bakes[at]


func _bytes(path: String) -> Dictionary:
	if not _pixels.has(path):
		var img := Image.new()
		img.load_png_from_buffer(FileAccess.get_file_as_bytes(path))
		img.convert(Image.FORMAT_RGBA8)
		_pixels[path] = {"data": img.get_data(), "wide": img.get_width()}
	return _pixels[path]


func _sample(picture: Dictionary, cell: int, uv: Vector2, channel: int) -> float:
	var wide: int = picture["wide"]
	var x := int((cell % 4 + clampf(uv.x, 0.001, 0.999)) * wide / 4.0)
	var y := int((cell / 4 + clampf(uv.y, 0.001, 0.999)) * wide / 4.0)
	return picture["data"][(y * wide + x) * 4 + channel] / 255.0


# The middle of a card's gas as it is drawn, in pixels from the hole: along its jet and square to the screen, each by how much
# of it shows.
func _gas_at(card: Dictionary, view: Dictionary, age: float, trouble: Array) -> Vector2:
	var middle := _drawn(card, view, age, Vector2.ZERO, trouble)
	var along := (_drawn(card, view, age, Vector2(0.0, 0.5), trouble) - middle) * 2.0
	card["along"] = along
	var tall: float = (card["left"]["card_spot"] as Vector2).length() * 2.0 / card["left"]["size"]
	var much: float = card["left"]["v_end_mix"].x
	var px := along.length() / tall   # in one card size
	var across := -along.orthogonal().normalized() * 0.6 * px   # the card is square to its jet and 0.6 of its size wide
	var jet_gas := _bake_gas(card, age)
	var end_gas := _end_gas(card, age, trouble) if much < 1.0 else Vector4.ZERO
	var of_jet := jet_gas.z * 0.6 * tall * much
	var of_end := end_gas.z * (1.0 - much)
	var off := (across * jet_gas.x + along * jet_gas.y) * of_jet + Vector2(end_gas.x, -end_gas.y) * px * of_end
	return middle + off / maxf(of_jet + of_end, 0.000001)


# How near the faint edge of the end view comes to the hole, counted out from the hole along the jet.
func _end_edge(card: Dictionary, view: Dictionary, age: float, trouble: Array) -> float:
	var key := _end_key(card)
	if not _edges.has(key):   # its widest, over the whole life and all the way round
		var widest := 0.0
		for f in CARD_FRAMES:
			for k in 24:
				var out := 0.2
				while out > widest:
					if _mixed(card, f / 15.0, Vector2(0.0, 1.0), Vector2.from_angle(k * TAU / 24.0) * out, {}, trouble)["gas"].w >= ALPHAS[0]:
						widest = out
					out -= 0.004
		_edges[key] = widest
	var middle := _drawn(card, view, age, Vector2.ZERO, trouble)
	var size := _drawn(card, view, age, Vector2(0.5, 0.0), trouble).distance_to(middle) / 0.3
	return middle.dot(view["away"]) - _edges[key] * size


# ---------------------------------------------------------------- the burning tick's flame

# Astra on PR 4608, round 7: a burning tick's flame was thrown 152 px across the ship as the camera passed its end, since its
# card still turned round under a cutoff. Followed here from the real tick, through the live vertex and picture lines.
func _tick_end_on(world: Node3D, cam: Camera3D, compat: bool) -> void:
	var fx := _new_fx(world, cam)
	fx.compat = compat
	var ship = _add_ship(fx, world, "T", "sunward", Vector3.ZERO, Basis(Vector3.RIGHT, deg_to_rad(TICK_LEAN)), Vector3(24.0, 2.2, 8.0))
	var how := "a burning tick" + (", Compatibility" if compat else "")
	var card := {}
	for pass_i in 2:   # the second one comes out of the pool, as in a real battle
		fx.tick("T", "fire")
		fx._run_later()
		var flame := fx.find_child("fx_tick_flame*", true, false) as MeshInstance3D
		if pass_i == 1 and flame != null:
			card = _card_of(flame)
		for i in (90 if pass_i == 0 else 0):
			fx.step(STEP)
	var found := not card.is_empty()
	if found:
		var mat: ShaderMaterial = card["mat"]
		_check(mat.shader == WEAP._weapon_shader(fx) and mat.shader.code.contains("#define COMPAT\n") == compat,
			"%s: its flame draws with the gun vents' own shader, so it adds none" % how)
		_flame_steps(how, card)
		_flame_turned(how, card)
		_art_at_the_end(how, card, 3.0)   # a hot flame starts at the fourth cell
		if not compat:
			_flame_along(how, card)
	_check(found and ship != null, "%s: a flame stands on the leaning deck" % how)
	fx.release(false)
	fx.free()
	await process_frame
	done += 1


func _card_of(mi: MeshInstance3D) -> Dictionary:
	var m := mi.material_override as ShaderMaterial
	return {"mat": m, "born": m.get_shader_parameter("born"), "life": m.get_shader_parameter("lifetime"),
		"in": {"MODEL_MATRIX": Projection(mi.global_transform)}, "root": -float(m.get_shader_parameter("root_shift")),
		"at": mi.global_position, "jet": -(m.get_shader_parameter("tear_normal") as Vector3), "drift": m.get_shader_parameter("velocity")}


# Where a card's root is by then: it drifts off the plating a little as it burns.
func _root_at(card: Dictionary, share: float) -> Vector3:
	return card["at"] + card["drift"] * (share * float(card["life"]))


# The lines of a card's fragment step between two marks, run on `inputs`. Returns every name they left behind.
func _lines(card: Dictionary, from_mark: String, to_mark: String, inputs: Dictionary, trouble: Array) -> Dictionary:
	var shader: Shader = (card["mat"] as ShaderMaterial).shader
	var at := [shader, from_mark]
	if not _pieces.has(at):
		var code := RegEx.create_from_string("//[^\\n]*").sub(shader.code, "", true)
		var from := code.find(from_mark, code.find("void fragment()"))
		var to := code.find(to_mark, from)
		_pieces[at] = VERTEX._tokens(code.substr(from, to - from)) if from >= 0 and to > from else PackedStringArray()
	var probes: Dictionary = card.get_or_add("lines", {})
	if not probes.has(from_mark):
		probes[from_mark] = Lines.new(card["mat"], {"fx_calm": 0.0})
		probes[from_mark]._body = _pieces[at]
	var probe: Lines = probes[from_mark]
	var left := probe.run(inputs)
	if (_pieces[at] as PackedStringArray).is_empty():
		trouble.append("no such lines: " + from_mark)
	if not probe.trouble.is_empty():
		trouble.append(probe.trouble)
	return left


# Which cell a card shows, as a share of the sixteen.
func _cell(card: Dictionary, share: float, trouble: Array) -> float:
	var cells: Dictionary = card.get_or_add("cells", {})
	if not cells.has(share):
		cells[share] = float(_lines(card, "float frame = ", "\n", {"age": share}, trouble)["frame"]) / 15.0
	return cells[share]


# Where a flame's gas is drawn, from the live lines alone: {"root": the pixel its root is on, "off": the middle of its gas from
# there, "end": how much of it is the end view, "apart": how far that lies from the picture along the jet, in card sizes, while
# both show}. Each part counts by its light.
func _flame_at(card: Dictionary, view: Dictionary, share: float, trouble: Array) -> Dictionary:
	var root_at := _drawn(card, view, share, Vector2(0.0, card["root"]), trouble)
	var spot_off: Vector2 = card["left"]["card_spot"]
	var tip := _drawn(card, view, share, Vector2(0.5, 0.0), trouble)
	var low := _drawn(card, view, share, Vector2(0.0, -0.5), trouble)
	var left: Dictionary = card["left"]
	var mid := low.lerp(root_at, 0.5 / (0.5 + card["root"]))
	var across := (tip - mid) * 2.0
	var along := (mid - low) * 2.0   # up the card, for its whole height
	var rows: Array[float] = []
	for y: float in [0.0, 1.0]:   # the picture's row at the top and the bottom of the card
		rows.append(_lines(card, "vec2 uv = atlas_rect", "vec2 spot_x", {"UV": Vector2(0.5, y), "v_tall": left.get("v_tall", 1.0)}, trouble)["uv"].y)
	var gas := _bake_gas(card, _cell(card, share, trouble))
	var px := across.length() / 0.6   # one card size
	var fold := along.length() / px / absf(rows[1] - rows[0])
	var much: float = (left["v_end_mix"] as Vector2).x
	var of_jet := gas.z * 0.6 * fold * much
	var jet_mid: Vector2 = mid + across * gas.x + along * (0.5 - (0.5 + gas.y - rows[0]) / (rows[1] - rows[0]))
	var end := _end_gas(card, _cell(card, share, trouble), trouble) if much < 1.0 else Vector4.ZERO
	var of_end := end.z * (1.0 - much)
	var end_mid: Vector2 = root_at + (Vector2(end.x, -end.y) - Vector2(spot_off.x, -spot_off.y) / (left["v_end_mix"] as Vector2).y) * px
	var light := maxf(of_jet + of_end, 0.000001)
	return {"root": root_at, "off": (jet_mid * of_jet + end_mid * of_end) / light - root_at, "end": 1.0 - much, "along": along,
		"apart": jet_mid.distance_to(end_mid) / px if minf(of_jet, of_end) > 0.15 * light else 0.0}


# The camera pitching past the flame's end: across Astra's own step, in steps of 0.00001 on either side of the old cutoff and
# right over the end, then all the way round it.
func _flame_steps(how: String, card: Dictionary) -> void:
	var rig := RIG.new()
	var share: float = TICK_AGE / card["life"]
	var look := func(pitch: float, far: float, yaw := -PI / 2.0, age := share) -> Dictionary:
		rig.callv("_set_pose", [yaw, pitch, far, Vector3.ZERO])
		return _view_from(rig.transform, _root_at(card, age), card["jet"], BATTLE_LENS)
	var end := deg_to_rad(TICK_LEAN)
	var trouble: Array = []
	for far: float in TICK_PX:
		var steps := {"Astra's step": TICK_PITCH, "a hair over the old cutoff": [end + 0.009995, end + 0.010005],
			"a hair over the other one": [end - 0.010005, end - 0.009995], "a hair over the end": [end - 0.000005, end + 0.000005]}
		var told := PackedStringArray()
		var worst := 0.0
		for step: String in steps:
			var gas: Array[Vector2] = []
			for pitch: float in steps[step]:
				var view: Dictionary = look.call(pitch, far)
				var now := _flame_at(card, view, share, trouble)
				gas.append(view["hole"] + now["root"] + now["off"])
			var move := gas[0].distance_to(gas[1])   # on the whole screen, with the ship's own small slide
			worst = maxf(worst, move)
			told.append("%s %.3f" % [step, move])
		_check(trouble.is_empty() and worst <= TICK_PX[far], "%s: at camera %d its gas never leaps over its end (px: %s)%s" % [
			how, far, ", ".join(told), "".join(trouble.slice(0, 1))])
		if card["mat"].shader.code.contains("#define COMPAT\n"):
			continue   # the vertex step is the same text there
		var most := 0.0
		var where := ""
		var pinned := 0.0
		var apart := 0.0
		var seen := 0
		var ends := 0
		for age: float in ([0.1, share, 0.7] if far == 26.0 else [share]):
			for yaw: float in [-PI / 2.0, -PI / 2.0 + 0.012]:   # straight over its end, and just past it
				var before := {}
				for i in range(-45, 100):
					var now := _flame_at(card, look.call(end + (i + 0.5) * 0.0045, far, yaw, age), age, trouble)
					pinned = maxf(pinned, (now["root"] as Vector2).length())
					apart = maxf(apart, now["apart"])
					if not before.is_empty():
						var move: float = (now["off"] as Vector2).distance_to(before["off"])
						seen += 1
						if move > most:
							most = move
							where = "%.4f past it, %.2f of its life" % [(i + 0.5) * 0.0045, age]
					ends += int(now["end"] == 1.0)
					before = now
		_check(trouble.is_empty() and seen == (864 if far == 26.0 else 288) and ends >= 10 and most <= TICK_PX[far],
			"%s: at camera %d no step of the orbit moves its gas more than %.2f px against its root (%s; %d steps, %d views all end on)" % [
				how, far, most, where, seen, ends])
		_check(pinned <= 0.05, "%s: at camera %d its root stays on the plating throughout (%.4f px off)" % [how, far, pinned])
		_check(apart > 0.0 and apart <= 0.10, "%s: at camera %d its two pictures lie on each other as one hands over (%.3f of a card apart)" % [
			how, far, apart])
	rig.free()


# Seen from its end the flame has to be the same at every pixel whichever way its card is turned, half turns included, and the
# card has to be under all of it. Then a crystal flame's rainbow edge, which is laid out by `pic`.
func _flame_turned(how: String, card: Dictionary) -> void:
	var trouble: Array = []
	var jet: Vector3 = card["jet"]
	var side := jet.cross(Vector3.RIGHT).normalized()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4602
	var turns := []
	for k in 8:
		var view := _view((jet + side.rotated(jet, k * TAU / 8.0) * 0.00002).normalized(), _root_at(card, 0.4), jet, 26.0, BATTLE_LENS)
		var seen := _flame_at(card, view, 0.4, trouble)
		var corners := []
		for corner: Vector2 in [Vector2.ZERO, Vector2(0.5, 0.0), Vector2(0.0, 0.5)]:
			corners.append([_drawn(card, view, 0.4, corner, trouble), card["left"]["card_spot"]])
		turns.append([seen, corners, card["left"]["v_end_mix"], card["left"].get("v_tall", 1.0)])
	var flips := -1.0
	for k in 4:
		flips = maxf(flips, (turns[k][0]["along"] as Vector2).normalized().dot((turns[k + 4][0]["along"] as Vector2).normalized()))
	var px: float = (turns[0][1][1][0] as Vector2).distance_to(turns[0][1][0][0]) / 0.3
	var uneven := 0.0
	var short := 0.0   # how far past the edge of its card any of the end view lies, in card sizes
	var most := 0.0
	for f in range(3, CARD_FRAMES):
		for r: float in [0.0, 0.05, 0.10, 0.15, 0.175]:
			var pixel := Vector2.from_angle(f * 1.7 + r * 40.0) * r * px
			var first := []
			for turn: Array in turns:
				var at: Vector2 = turn[1][0][0]
				var x: Vector2 = (turn[1][1][0] - at) * 2.0
				var y: Vector2 = (turn[1][2][0] - at) * 2.0
				var local := Vector2((pixel - at).dot(x) / x.length_squared(), (pixel - at).dot(y) / y.length_squared())
				short = maxf(short, maxf((absf(local.x) - 0.5) * x.length(), (absf(local.y) - 0.5) * y.length()) / px)
				var middle: Vector2 = turn[1][0][1]
				var spot: Vector2 = middle + (turn[1][1][1] - middle) * 2.0 * local.x + (turn[1][2][1] - middle) * 2.0 * local.y
				var pic: Vector2 = _lines(card, "vec2 uv = atlas_rect", "vec2 spot_x", {"UV": Vector2(0.5 + local.x, 0.5 - local.y), "v_tall": turn[3]}, trouble).get("pic", Vector2.ZERO)
				var left := _mixed(card, f / 15.0, turn[2], spot, {"pic": pic, "gas": Vector4(rng.randf(), rng.randf(), rng.randf(), rng.randf()),
					"thick": Vector3(rng.randf(), rng.randf(), rng.randf()), "normal": Vector3(rng.randfn(), rng.randfn(), 1.0).normalized()}, trouble)
				most = maxf(most, (turn[2] as Vector2).x)
				var seen := [left["gas"], left["thick"], left["normal"], left["pic"]]
				if first.is_empty():
					first = seen
				for part in 4:   # by how much of it shows
					uneven = maxf(uneven, (seen[part] - first[part]).length() * (1.0 if part == 0 else first[0].w))
	_check(trouble.is_empty() and flips < -0.999 and most == 0.0 and uneven <= 0.01 and short <= 0.0,
		"%s: seen from its end it draws the same at every pixel, however its card is turned (8 turns, %.3f, uneven by %.6f), and its card is under all of it (%.3f past)%s" % [
			how, flips, uneven, short, "".join(trouble.slice(0, 1))])
	_check(turns.all(func(turn: Array) -> bool: return (turn[0]["off"] as Vector2).length() <= 0.1),
		"%s: and its gas rests on its root (%.3f px off)" % [how, (turns[0][0]["off"] as Vector2).length()])
	var used := RegEx.create_from_string("prism_edge\\([^;]*, pic\\);").search_all((card["mat"] as ShaderMaterial).shader.code).size()
	_check(used == 2, "%s: the rainbow edge of a crystal flame is laid out the same way (%d uses)" % [how, used])


# Anywhere but near its end a flame has to look as it did: the live lines against the shared flipbook shader's own, on a copy of
# its settings, at the card's corners. Its lift off the plating, which sets how it fades into the hull, holds at every angle.
func _flame_along(how: String, card: Dictionary) -> void:
	var trouble: Array = []
	var plain := card.duplicate()
	for own in ["probe", "cells", "lines"]:
		plain.erase(own)
	var mat: ShaderMaterial = card["mat"]
	var stock := ShaderMaterial.new()
	stock.shader = Shader.new()
	stock.shader.code = SH.DEATH_FLIPBOOK
	for row: Dictionary in stock.shader.get_shader_uniform_list():
		stock.set_shader_parameter(row["name"], mat.get_shader_parameter(row["name"]))
	stock.set_shader_parameter("size_divisor", 1.0)
	plain["mat"] = stock
	var off := [0.0, 0.0, 0.0]   # in pixels, in the picture, in depth
	var seen := 0
	for shown: float in [0.0, 0.05, 0.2, 0.3, ALONG + 0.001, 0.6, 0.8, 1.0]:
		for k in 5:
			var side: Vector3 = (card["jet"] as Vector3).cross(Vector3.RIGHT).normalized().rotated(card["jet"], k * 1.3)
			for way: float in [1.0, -1.0]:   # towards the camera, and away
				var view := _view((card["jet"] * sqrt(maxf(1.0 - shown * shown, 0.0)) * way + side * shown).normalized(), card["at"], card["jet"],
					26.0 if k % 2 else 170.0, BATTLE_LENS)
				for corner: Vector2 in [Vector2(-0.5, -0.5), Vector2(0.5, 0.5)]:
					var share := k / 5.0
					var here := _drawn(card, view, share, corner, trouble)
					var now: Dictionary = card["left"].duplicate()
					var was := _drawn(plain, view, share, corner, trouble)
					off[2] = maxf(off[2], absf(now["particle_depth"] - plain["left"]["particle_depth"]))
					if shown < ALONG:
						continue
					seen += 1
					off[0] = maxf(off[0], here.distance_to(was))
					var at := {"UV": Vector2(corner.x + 0.5, 0.5 - corner.y), "v_tall": now.get("v_tall", 1.0)}
					off[1] = maxf(off[1], (_lines(card, "vec2 uv = atlas_rect", "vec2 spot_x", at, trouble)["uv"] as Vector2).distance_to(
						_lines(plain, "vec2 uv = atlas_rect", "vec2 spot_x", at, trouble)["uv"]))
					off[1] = maxf(off[1], absf(_cell(card, share, trouble) - _cell(plain, share, trouble)) + 1.0 - now["v_end_mix"].x)
	_check(trouble.is_empty() and seen == 80 and off[0] <= 0.01 and off[1] <= 0.0001,
		"%s: from %.1f degrees off its end it is drawn as the shared shader draws it (%d corners, %.5f px and %.6f of the picture off)%s" % [
			how, rad_to_deg(asin(ALONG)), seen, off[0], off[1], "".join(trouble.slice(0, 1))])
	var calm := {"fx_calm": 1.0, "gas": Vector4.ONE * 0.6, "fade": 0.8, "soft": 0.9, "elapsed": 0.1}
	var shows: float = _lines(card, "ALPHA = gas.a", "if (fade_soft_opacity)", calm, trouble).get("ALPHA", -1.0)
	var showed: float = _lines(plain, "ALPHA = gas.a", "if (fade_soft_opacity)", calm, trouble).get("ALPHA", -2.0)
	_check(trouble.is_empty() and is_equal_approx(shows, showed), "%s: and it is no fainter than it was under Reduce Flashing (%.4f, was %.4f)" % [
		how, shows, showed])
	_check(off[2] <= 0.001, "%s: it stands as far off the plating as it always did, from every side (%.6f)" % [how, off[2]])


# A crowded salvo is what sends vents to the batch: a key pair elsewhere, and four volleys in the air.
func _salvo(fx: FX, on: bool) -> void:
	fx.director.pair = ["a", "b"] if on else []
	var t: float = fx.now
	fx.director._volleys = PackedFloat64Array([t, t, t, t] if on else [])


# Every stock death picture a battle must leave on disk.
func _unused() -> Array:
	var out: Array = []
	for ch: String in CHANNELS:
		for band in ["small", "cruiser", "capital"]:
			out.append("res://fx/atlases/rebake/s0/death/%s/flash_%s.png" % [band, ch])
			for kind in ["flash", "vent", "cool"]:
				var p := DEATH_STOCK + "%s/%s_%s.png" % [band, kind, ch]
				if not ATLAS_STOCK.live_death_paths().has(p):
					out.append(p)
	return out


# The bans of issue 4602, by path shape, so a new row in either list cannot slip past the exact list above.
func _banned(paths: Array) -> Array:
	return paths.filter(func(p) -> bool:
		var s := str(p)
		return s.contains("rebake/s0/death/") or s.contains("death/capital/") or s.contains("death/small/vent_") \
			or ["flash_", "cool_", "vent_flow"].any(func(stem: String) -> bool: return s.contains("death/cruiser/" + stem)))


func _common_list() -> void:
	var live := ATLAS_STOCK.live_death_paths()
	var want: Array[String] = []
	for ch: String in CHANNELS:
		want.append_array([DEATH_STOCK + "small/flash_%s.png" % ch, DEATH_STOCK + "small/cool_%s.png" % ch, VENT + ch + ".png"])
	want.append_array([DEATH_STOCK + "cruiser/vent_color.png", DEATH_STOCK + "cruiser/vent_thickness.png"])
	live.sort()
	want.sort()
	_check(live == want, "the live death list is the small flash and cool, the 4K vent and the metal jets' two (%s)" % str(live))
	_check(live.all(func(p: String) -> bool: return ResourceLoader.exists(p)), "every live death picture is on disk")
	var common := ATLAS_STOCK.common_fx_paths()
	_check(live.all(func(p: String) -> bool: return common.has(p)), "the title screen loads every live death picture")
	_check(_banned(common).is_empty(), "the title screen loads no unused death picture (%s)" % str(_banned(common)))
	# RULEBOOK 3.3: the files stay, only the loading stops.
	_check(_unused().size() == 28 and _unused().all(func(p: String) -> bool: return ResourceLoader.exists(p)),
		"all 28 unused death pictures stay on disk (%d)" % _unused().size())
	done += 1


func _warmed_battle(fx: FX) -> void:
	var asked := fx._common_fx_atlas_paths().keys()
	_check(asked.size() > 11 and _banned(asked).is_empty(), "a battle asks for no unused death picture (%s)" % str(_banned(asked)))
	_check(ATLAS_STOCK.live_death_paths().all(func(p: String) -> bool: return asked.has(p)), "a battle asks for every live one")
	var bucket := ATLAS_STOCK.bucket_paths(ATLAS_STOCK.COMMON_BUCKET)
	_check(fx.warmed and bucket.size() > 11 and _banned(bucket).is_empty(),
		"the warmed common bucket holds no unused death picture (%d held, %s)" % [bucket.size(), str(_banned(bucket))])
	_check(ATLAS_STOCK.live_death_paths().all(func(p: String) -> bool: return bucket.has(p)), "and holds every live one")
	# The warm-up's own materials: what they bound is what a battle keeps in video memory.
	var bound: Array = (fx.dstate.get("death_atlases", {}) as Dictionary).keys() \
		+ (fx.dstate.get("production_atlases", {}) as Dictionary).keys()
	_check(bound.size() > 11 and _banned(bound).is_empty(),
		"the warm-up binds no unused death picture (%d bound, %s)" % [bound.size(), str(_banned(bound))])
	_check(fx.late_shader_count() == 0, "the shorter warm-up leaves no shader for the first shot")
	done += 1
