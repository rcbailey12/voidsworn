extends SceneTree
# Issue 3062 run 4 (Neon r3 blocker 1): why the dark derelicts crush to pure black at camera 26 under the landmark light.
# Draws burnt hulk materials (assets/ships/a4_props.gd derelict, the board's own path) on a hull-like box at four turns
# and a sphere, at the bench's camera 26 (camera_rig a -PI/2, b 0.98), behind the battle's light rig (LOOK.apply, both
# rims and the front fill), three ways: "control" as main's bench drew it (the fixed V2 key and fill, the scorch as main
# made it, down to 0.0001 linear), "landmark, old scorch" (the key and fill the props board gets from LOOK.landmark_rig,
# the directions head/probe.txt printed in LIGHT3062R4, on main's scorch: run 3's state) and "head" (that light, with the
# scorch held at R425's floor, run 4). It prints the share of hull pixels with max RGB <= 4 (Neon's black measure) and
# head / control. Stand-in hulls, not the hulks' glb: the PC look_bench props rows are the proof; this shows the cause.
# It also prints each derelict material's effective albedo where it is burnt and where it is not (R425's 0.005 floor).
# Needs a renderer: VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" \
#   godot --rendering-driver vulkan --path godot --script res://render/test/derelict_floor_probe.gd [-- --out DIR]
# Exit code: 0 when every row is within LIMIT of control, 1 otherwise (a measuring probe, not in godot_checks.txt).

const GUARD := preload("res://tools/ci/check_guard.gd")
const LOOK := preload("res://render/look.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const CAMRIG := preload("res://render/camera_rig.gd")

const W := 640
const H := 360
const LIMIT := 1.5
# The props board's directions (LIGHT3062R4 head/probe.txt, open map with a backdrop planet), toward each source.
const LM_KEY := Vector3(0.976, 0.130, 0.175)
const LM_FILL := Vector3(-0.619, 0.204, -0.759)
# Stand-ins for the live paint (linear luma about 0.03, R425's Hullbreaker 0.027) on metal, as the hulks' glb paint is.
const PAINT := {
	"hullbreakers": Color(0.36, 0.12, 0.10),
	"sunward": Color(0.22, 0.21, 0.20),
	"meridian": Color(0.50, 0.55, 0.60),
}

var vp: SubViewport
var world: Node3D
var env: Environment
var key: DirectionalLight3D
var fill: DirectionalLight3D
var cam
var hulls: Array = []
var out_dir := ""
var failures := 0


func _init() -> void:
	GUARD.arm(self, "derelict_floor_probe", 900.0)
	var a := OS.get_cmdline_user_args()
	var i := a.find("--out")
	if i >= 0 and i + 1 < a.size():
		out_dir = a[i + 1]
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _paint(fac: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = PAINT[fac]
	m.metallic = 0.7
	m.roughness = 0.45
	m.set_meta("look_hull", true)
	return m


func _setup() -> void:
	vp = SubViewport.new()
	vp.size = Vector2i(W, H)
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	world = Node3D.new()
	vp.add_child(world)
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.01, 0.012, 0.02)
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	key = DirectionalLight3D.new()
	world.add_child(key)
	fill = DirectionalLight3D.new()
	world.add_child(fill)
	LOOK.apply(env, key, fill, {"quality": "high"})   # high: lavapipe crashes on the max-only screen passes
	LOOK.rim_light(key)
	cam = CAMRIG.new()
	world.add_child(cam)
	cam.input_enabled = false
	cam.keyboard_enabled = false
	cam.current = true
	cam.a = -PI / 2.0
	cam.b = 0.98
	cam.r = 26.0
	cam.t = Vector3.ZERO
	cam.snap()


# One faction's hulk stand-in: a long box at four turns and a sphere, under a node with the hulk meta (so look_rim.gd
# treats it as the board's derelict), lined up across the frame.
func _hulk(fac: String, mat: BaseMaterial3D) -> Node3D:
	var n := Node3D.new()
	n.set_meta("hulk_faction", fac)
	world.add_child(n)
	var box := BoxMesh.new()
	box.size = Vector3(5.0, 1.6, 1.8)   # a hull-like slab, broadside on at some turns
	var sph := SphereMesh.new()
	sph.radius = 1.6
	sph.height = 3.2
	var xs := [-9.0, -3.0, 3.0, 9.0]
	for k in 4:
		var mi := MeshInstance3D.new()
		mi.mesh = box
		mi.material_override = mat
		mi.position = Vector3(xs[k], 0.0, -2.5)
		mi.rotation = Vector3(0.0, deg_to_rad(20.0 + 40.0 * k), deg_to_rad(8.0))
		n.add_child(mi)
	var s := MeshInstance3D.new()
	s.mesh = sph
	s.material_override = mat
	s.position = Vector3(0.0, 0.0, 4.0)
	n.add_child(s)
	return n


func _aim(l: DirectionalLight3D, toward: Vector3) -> void:
	var d := -toward.normalized()
	l.transform = Transform3D(Basis.looking_at(d, Vector3.UP), Vector3.ZERO)


func _frames(k: int) -> void:
	for i in k:
		await process_frame


func _mask(n: Node3D) -> Image:
	var white := StandardMaterial3D.new()
	white.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	white.albedo_color = Color.WHITE
	var keep := {}
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		keep[mi] = (mi as MeshInstance3D).material_override
		(mi as MeshInstance3D).material_override = white
	var bg := env.background_color
	env.background_color = Color.BLACK
	var glow := env.glow_enabled
	env.glow_enabled = false
	await _frames(4)
	var img := vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	for mi in keep:
		(mi as MeshInstance3D).material_override = keep[mi]
	env.background_color = bg
	env.glow_enabled = glow
	return img


func _black_share(img: Image, mask: Image) -> Vector2:
	var n := 0
	var b := 0
	for y in H:
		for x in W:
			if mask.get_pixel(x, y).r < 0.5:
				continue
			# the hull's edge pixels blend with the background under MSAA: count only pixels whose neighbours are hull too
			if x == 0 or y == 0 or x == W - 1 or y == H - 1 or mask.get_pixel(x - 1, y).r < 0.5 or mask.get_pixel(x + 1, y).r < 0.5 \
					or mask.get_pixel(x, y - 1).r < 0.5 or mask.get_pixel(x, y + 1).r < 0.5:
				continue
			n += 1
			var c := img.get_pixel(x, y)
			if maxf(c.r, maxf(c.g, c.b)) * 255.0 <= 4.5:
				b += 1
	return Vector2(b, n)


func _albedo_note(fac: String) -> void:
	var m := A4P.derelict(_paint(fac), fac)
	var base := A4P.effective_luma(Color.WHITE, m.albedo_color)
	var burnt := base
	if m.detail_enabled and m.detail_albedo != null:
		var ramp := (m.detail_albedo as NoiseTexture2D).color_ramp if m.detail_albedo is NoiseTexture2D else null
		var lo := 1.0
		if ramp != null:
			for c in ramp.colors:
				lo = minf(lo, A4P.linear_luma(c))
		burnt = base * lo
	print("  %s derelict: effective albedo %.4f unburnt, %.5f in the scorch (R425 floor %.3f)" % [fac, base, burnt,
		A4P.HULK_BAND.x])


func _run() -> void:
	_setup()
	print("derelict_floor_probe (issue 3062 run 4)")
	for fac in PAINT:
		_albedo_note(fac)
	for fac in PAINT:
		var head_mat := A4P.derelict(_paint(fac), fac)
		var old_mat := A4P.derelict(_paint(fac), fac)
		if old_mat.detail_enabled:   # main's scorch: the patch multiplier with no floor under it
			var w := A4P.wound_of(fac)
			old_mat.detail_albedo = A4P.burn_texture(fac, clampf(float(w.get("hulk_soot", w.get("wreck_soot", 0.0))), 0.0, 1.0),
				w.get("scorch_col", [0.1, 0.1, 0.1]), 0.0)
		var n := _hulk(fac, old_mat)
		await _frames(6)
		var mask := await _mask(n)
		var share := {}
		for mode in ["control", "landmark_old_scorch", "head"]:
			var use := head_mat if mode == "head" else old_mat
			for mi in n.find_children("*", "MeshInstance3D", true, false):
				(mi as MeshInstance3D).material_override = use
			if mode == "control":
				LOOK.aim_key(key)
				_aim(fill, -LOOK.FILL_DIR)
			else:
				_aim(key, LM_KEY)
				_aim(fill, LM_FILL)
			await _frames(8)
			var img := vp.get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			if out_dir != "":
				DirAccess.make_dir_recursive_absolute(out_dir)
				preload("res://tools/picture_provenance.gd").save_png(img, out_dir.path_join("%s_%s.png" % [fac, mode]),
					preload("res://tools/picture_provenance.gd").capture_stage())
			var s := _black_share(img, mask)
			share[mode] = s.x / maxf(s.y, 1.0)
			print("  %s %s: max RGB <= 4 on %d of %d hull pixels (%.2f%%)" % [fac, mode, int(s.x), int(s.y), 100.0 * share[mode]])
		var ratio: float = share["head"] / maxf(share["control"], 0.0005)
		var ok: bool = ratio <= LIMIT or share["head"] <= 0.01
		print("  %s head / control %.2fx (run 3 state %.2fx): %s" % [fac, ratio,
			share["landmark_old_scorch"] / maxf(share["control"], 0.0005), "ok" if ok else "OVER %.1fx" % LIMIT])
		if not ok:
			failures += 1
		world.remove_child(n)
		n.queue_free()
		await _frames(2)
	print("derelict_floor_probe: %s (%d over)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)
