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
const PARTS := 7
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
# How much of a jet the camera sees, as a share of its length. Under END_ON it is seen from its end, where it draws as a
# round puff sliding onto its hole, so up to half of that puff (END_SPILL, in pixels at camera 26) lies on the far side.
const END_ON := 0.045
const END_SPILL := 36.0
const POLE := [0.0, 0.0001, 0.005, 0.01, 0.02, 0.05, 0.15]
const STEP := 1.0 / 60.0
const STEP_PX := 1.0   # the most a puff may move in one frame while the camera stands still and looks nearly down the jet
const TURN_PX := 45.0   # and in one degree of camera travel past the jet's end, at camera 26. A flip is over 1,000

var failures := 0
var checks := 0
var _gas := {}   # each picture is read once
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
	await _end_on(world, cam)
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


func _add_ship(fx: FX, world: Node3D, id: String, faction: String, at: Vector3, lean := Basis.IDENTITY):
	var body := Node3D.new()
	world.add_child(body)
	body.transform = Transform3D(lean, at)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(12.0, 2.2, 4.4)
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
		card["probe"] = VERTEX.new(card["mat"], {"scene_t": 0.0, "fx_px": 1.0, "fx_calm": 0.0, "fx_gain": 1.0})
	var probe: RefCounted = card["probe"]
	var inputs: Dictionary = (card["in"] as Dictionary).merged(view["in"])
	inputs["scene_t"] = float(card["born"]) + float(card["life"]) * share
	inputs["VERTEX"] = Vector3(spot.x, spot.y, 0)
	var clip: Vector4 = probe.run(inputs).get("POSITION", Vector4.ZERO)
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
	var out := {"trouble": [], "side": INF}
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
					if gap < out[alpha][0]:
						out[alpha] = [gap, "puff %d frame %d, seen from %d degrees round and %d up" % [c + 1, f, look.x, look.y]]
					if look == VIEWS[0] and alpha == ALPHAS[0]:
						out["side"] = minf(out["side"], gap)
	return out


# The rule behind it, for any frame: the line VENT_SEAT back from the card's middle, which no gas is ever behind, is never
# drawn behind the hole, and neither is the card's far end. Seen from all over the sphere and from close round the jet,
# through both lenses, with the hole in the middle of the screen and out near its edges. A jet seen from its end counts on
# its own. Returns [least pixels, where, how many places were measured, least pixels end on, how many of those].
func _seat_over_sphere(cards: Array, at: Vector3, out_dir: Vector3, trouble: Array) -> Array:
	var least := [INF, "nothing seen", 0, INF, 0]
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
							_check(gaps["side"] <= HOLD * 26.0 / far, "%s: side on at camera %d the plume starts at its hole (%.1f px out)" % [
								how, far, gaps["side"]])
						var trouble: Array = []
						var least := _seat_over_sphere(cards, hole["p"], hole["n"], trouble)
						_check(trouble.is_empty() and least[0] >= -0.01 and least[2] == (DIRECTIONS + RING.size() * 4) * 15,
							"%s: from %d places all over the sphere no gas can be behind its hole (nearest %.2f px out: %s)" % [
								how, least[2] - least[4], least[0], least[1]])
						_check(least[4] >= 36 and least[4] <= 200 and least[3] >= -END_SPILL,
							"%s: seen from its end (%d places) it reaches no further back than half a round puff (%.1f px)" % [
								how, least[4], least[3]])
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
func _end_on(world: Node3D, cam: Camera3D) -> void:
	var fx := _new_fx(world, cam, true)
	var lean := Basis(Vector3.RIGHT, deg_to_rad(-11.0))
	var ship = _add_ship(fx, world, "leaning", "sunward", Vector3.ZERO, lean)
	var hatch := {"p": lean * Vector3(0.0, 1.1, 0.0), "n": lean * Vector3.UP}
	var shots := {   # how it is fired, and where the game's camera stands
		"a gauss exit": [func() -> Dictionary:
			var shot := {"p": lean * Vector3(0.0, 0.0, -2.2), "n": lean * Vector3.FORWARD}
			WEAP._gauss_punch(fx, ship, shot, fx.now - 0.2, lean * Vector3.BACK, Color(1.0, 0.7, 0.3), 1.0, 3)
			fx._run_later()
			return shot.get("exit", {}), lean * Vector3.BACK, [-PI / 2.0, deg_to_rad(77.0), 26.0, Vector3(0.0, 0.0, 3.39457)]],
		"a deck hatch": [func() -> Dictionary:
			WEAP._torp_hatch_fx(fx, hatch["p"], hatch["n"], lean * Vector3(-0.9, 0.3, 0.0), fx.now - 0.1, 1.0, "meridian", ship)
			fx._run_later()
			return hatch, hatch["n"], [PI / 2.0, deg_to_rad(11.0) - 0.0098, 26.0, hatch["p"]]],
	}
	var rig := RIG.new()
	for shot_name: String in shots:
		for batched in [false, true]:
			var how: String = shot_name + (", in a salvo's batch" if batched else ", on its own")
			_salvo(fx, batched)
			(shots[shot_name][0] as Callable).call()
			for i in 90:   # the round after this one comes out of the pool, as in a real battle
				fx.step(STEP)
			_salvo(fx, batched)
			var hole: Dictionary = (shots[shot_name][0] as Callable).call()
			var cards := _vent_cards(fx, batched)
			var jet: Vector3 = shots[shot_name][1]
			var found: bool = cards.size() == 4 and hole.has("p") and (hole["n"] as Vector3).is_equal_approx(jet)
			_check(found, "%s: four puffs stand on a leaning hull (%d)" % [how, cards.size()])
			if found:
				for lens: float in [BATTLE_LENS, LENS]:
					rig.callv("_set_pose", shots[shot_name][2])
					_still_camera("%s, lens %d" % [how, lens], cards, _view_from(rig.transform, hole["p"], jet, lens))
				_past_the_end(how, cards, hole["p"], jet)
				_round_end_on(how, cards, hole["p"], jet)
			_salvo(fx, false)
			for i in 90:
				fx.step(STEP)
	rig.free()
	fx.release(false)
	fx.free()
	await process_frame
	done += 1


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
			var middle := _drawn(card, view, share, Vector2.ZERO, trouble)
			points = minf(points, (_drawn(card, view, share, Vector2(0.0, 0.5), trouble) - middle).normalized().dot(view["away"]))
			back = minf(back, middle.dot(view["away"]))
			if before.is_finite():
				move = maxf(move, middle.distance_to(before))
			before = middle
			seen += 1
			if c == 0:
				first.append("%.1f" % middle.dot(view["away"]))
	print("  %s: the first puff's middle, frame by frame, in px out from the hole: %s" % [how, " ".join(first)])
	_check(trouble.is_empty() and seen >= 50 and view["shown"] > 0.005 and view["shown"] < 0.01 and points > 0.999,
		"%s: no puff ever flips under a still camera (%d puff frames, %.4f of the jet shows, pointing %.4f)" % [
			how, seen, view["shown"], points])
	_check(back >= 0.0 and move <= STEP_PX, "%s: every puff stays on its side of the hole (%.1f px out) and moves %.2f px a frame at most" % [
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
		for k in 12:
			var view: Dictionary = look.call(Vector2.from_angle((k + rng.randf()) * TAU / 12.0) * shown, LENS if k % 2 else BATTLE_LENS)
			for card: Dictionary in cards:
				var share := rng.randf_range(0.0, 0.99)
				var middle := _drawn(card, view, share, Vector2.ZERO, trouble)
				views += 1
				if shown == 0.0:
					dead_on = maxf(dead_on, middle.length())
					continue
				points = minf(points, (_drawn(card, view, share, Vector2(0.0, 0.5), trouble) - middle).normalized().dot(view["away"]))
				# It slides off the hole no faster than the jet turns.
				var rate := middle.length() / rad_to_deg(asin(shown)) * (1.0 if k % 2 else wider)
				if rate > worst[0]:
					worst = [rate, "puff %d with %.4f of the jet showing" % [cards.find(card) + 1, shown]]
	_check(trouble.is_empty() and views == POLE.size() * 48 and points > 0.999,
		"%s: from %d places round the jet's end all four puffs point the way it flies (%.5f)" % [how, views, points])
	_check(dead_on <= 0.05, "%s: dead on, every puff sits on its hole (%.3f px off)" % [how, dead_on])
	var leaps := 0
	for i in POLE.size() * 2:
		var miss: float = POLE[i / 2]
		var way := Vector2.from_angle(rng.randf() * TAU)
		var share := rng.randf_range(0.0, 0.99)
		var before: Array = []
		var was := 0.0
		for deg: float in [-9.0, -5.0, -2.5, -1.2, -0.5, -0.1, -0.01, 0.01, 0.1, 0.5, 1.2, 2.5, 5.0, 9.0]:
			var view: Dictionary = look.call(way * sin(deg_to_rad(deg)) + way.orthogonal() * miss, LENS if i % 2 else BATTLE_LENS)
			for c in cards.size():
				var middle := _drawn(cards[c], view, share, Vector2.ZERO, trouble)
				if before.size() == 4:
					var rate: float = middle.distance_to(before[c]) / (deg - was) * (1.0 if i % 2 else wider)
					leaps += 1
					if rate > worst[0]:
						worst = [rate, "puff %d walking %.4f past the end, at %.2f degrees" % [c + 1, miss, deg]]
					before[c] = middle
				else:
					before.append(middle)
			was = deg
	_check(trouble.is_empty() and leaps == POLE.size() * 2 * 13 * 4 and worst[0] <= TURN_PX,
		"%s: no puff leaps as the camera passes the jet's end (%d moves, at most %.1f px a degree: %s)" % [how, leaps, worst[0], worst[1]])


# Dead on there is no way to point, so the open gas has to be as tall as it is wide.
func _round_end_on(how: String, cards: Array, at: Vector3, jet: Vector3) -> void:
	var gas := _gas_rows(_tex(cards[0]["mat"], "atlas").resource_path)
	var view := _view(jet, at, jet, 26.0, LENS)
	var trouble: Array = []
	var span := Vector2(INF, 0.0)
	for card: Dictionary in cards:
		var tall := _drawn(card, view, 0.5, Vector2(0.0, 0.5), trouble).distance_to(_drawn(card, view, 0.5, Vector2(0.0, -0.5), trouble))
		var wide := _drawn(card, view, 0.5, Vector2(0.5, 0.0), trouble).distance_to(_drawn(card, view, 0.5, Vector2(-0.5, 0.0), trouble))
		for f in range(4, CARD_FRAMES):   # the gas has opened by the fifth frame
			var rows: Vector2 = gas[ALPHAS[0]][f]
			var ratio: float = tall * (rows.y - rows.x) / maxf(wide * gas["wide"][f], 0.001)
			span = Vector2(minf(span.x, ratio), maxf(span.y, ratio))
	_check(trouble.is_empty() and span.x >= 0.8 and span.y <= 1.25,
		"%s: dead on, the open gas is a round puff (%.2f to %.2f as tall as wide)" % [how, span.x, span.y])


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
