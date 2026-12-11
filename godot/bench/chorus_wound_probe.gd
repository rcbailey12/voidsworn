extends SceneTree
# Issue 3019 cloud probe: one heavy Chorus wound on a stand-in organic capsule hull, Forward+ (lavapipe in the cloud).
# VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver vulkan
#   --path godot --script res://bench/chorus_wound_probe.gd -- <out dir>. A direction check only: not the real hull or the game look.
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const WW := preload("res://fx/weapon_weight.gd")
var out := ""
var mode := ""

func _init():
	out = OS.get_cmdline_user_args()[0]
	# Run 4: "step" hits a flank whose skin steps back past the old cut floor (0.63 R) inside the top of the mouth, like
	# B16_23's flank falling away under its dorsal ridge (the straight bar and tab, Neon look r3); "death" splits the
	# stand-in after the hit and shoots the rupture burst.
	mode = OS.get_cmdline_user_args()[1] if OS.get_cmdline_user_args().size() > 1 else ""
	process_frame.connect(_run, CONNECT_ONE_SHOT)

func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	preload("res://tools/picture_provenance.gd").save_png(root.get_viewport().get_texture().get_image(),
		out + "/" + name + ".png", "cloud direction check")
	print("saved ", name)

func _run():
	OS.set_environment("VS_LAYER_SPLIT", "all,scorch")   # issue 3123: "all" leaves scorch out
	LAYERS.reset()
	root.size = Vector2i(1280, 720)
	var world := Node3D.new(); root.add_child(world)
	var env := WorldEnvironment.new(); env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.01, 0.012, 0.02)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.25, 0.27, 0.32)
	env.environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	world.add_child(env)
	var sun := DirectionalLight3D.new(); sun.light_energy = 2.6
	sun.rotation_degrees = Vector3(-38, 35, 0); world.add_child(sun)
	var fx := FX.new(); fx.manual = true; world.add_child(fx); fx.setup({"quality": "high", "shake": 0.0})
	var holder := Node3D.new(); world.add_child(holder)
	var model := MeshInstance3D.new()
	var slim := mode == "step"
	var hull_r := 3.0
	var cap := CapsuleMesh.new(); cap.radius = hull_r; cap.height = 18.0; cap.radial_segments = 96; cap.rings = 48
	var am := ArrayMesh.new(); am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, cap.get_mesh_arrays())
	model.mesh = am
	model.rotation_degrees = Vector3(0, 0, 90)
	if slim:
		# Lower flank face at z = 3 up to y = 0.3, upper flank stepped 0.75 back above it.
		var st := SurfaceTool.new()
		for b in [[Vector3(18, 3.3, 6), Vector3(0, -1.35, 0)], [Vector3(18, 2.7, 4.5), Vector3(0, 1.65, 0)]]:
			var bm := BoxMesh.new(); bm.size = b[0]
			bm.subdivide_width = 36; bm.subdivide_height = 12; bm.subdivide_depth = 8
			st.append_from(bm, 0, Transform3D(Basis.IDENTITY, b[1]))
		model.mesh = st.commit()
		model.rotation_degrees = Vector3.ZERO
	var mat := StandardMaterial3D.new(); mat.albedo_color = Color(0.16, 0.10, 0.07); mat.roughness = 0.12 if slim else 0.55
	model.set_surface_override_material(0, mat)
	holder.add_child(model)
	# Run 2: raised chitin bands with flat side walls (their discs cross the hull, like B16_23's stepped ribs) and a
	# built-interior "+" of two plates just under the skin at the hit, as on B16_23 in run 1.
	var meshes: Array = [model]
	for k in (0 if slim else 7):
		var rib := MeshInstance3D.new()
		var cyl := CylinderMesh.new(); cyl.top_radius = 3.1; cyl.bottom_radius = 3.1; cyl.height = 0.45; cyl.radial_segments = 96
		var rm := ArrayMesh.new(); rm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, cyl.get_mesh_arrays())
		rib.mesh = rm
		rib.rotation_degrees = Vector3(0, 0, 90)
		rib.position = Vector3(-3.0 + k * 1.0, 0, 0)
		var rmat := StandardMaterial3D.new(); rmat.albedo_color = Color(0.20, 0.13, 0.08); rmat.roughness = 0.5
		rib.set_surface_override_material(0, rmat)
		holder.add_child(rib)
		meshes.append(rib)
	# Run 3: a raised shelf standing well over the skin across the top of the hit (B16_23's dorsal step), glossy, so an
	# uncut straight bar shows if the bowl cut stops too low.
	var shelf := MeshInstance3D.new()
	var sb := BoxMesh.new(); sb.size = Vector3(3.2, 0.25, 1.4)
	var sm := ArrayMesh.new(); sm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sb.get_mesh_arrays())
	shelf.mesh = sm
	shelf.position = Vector3(0, 0.55, 3.0)
	var smat := StandardMaterial3D.new(); smat.albedo_color = Color(0.22, 0.15, 0.09); smat.roughness = 0.15
	shelf.set_surface_override_material(0, smat)
	if not slim:
		holder.add_child(shelf)
		meshes.append(shelf)
	var plus := MeshInstance3D.new()
	var pm := ArrayMesh.new()
	var inner := StandardMaterial3D.new(); inner.albedo_color = Color(0.5, 0.4, 0.2); inner.resource_name = "chorus_organ"
	inner.set_meta("fx_authored_interior", true)
	for dims in [Vector3(0.12, 2.2, 0.12), Vector3(2.2, 0.12, 0.12)]:
		var box := BoxMesh.new(); box.size = dims
		pm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		pm.surface_set_material(pm.get_surface_count() - 1, inner)
	plus.mesh = pm
	plus.position = Vector3(0, 0, hull_r - 0.15)
	if not slim:
		holder.add_child(plus)
		meshes.append(plus)
	fx.add_ship("T", holder, {"faction": "chorus", "cls": "Cruiser", "size": 1.0, "shielded": false, "meshes": meshes})
	var target = fx.ship("T")
	var look := DEATH.rupture_palette(target)
	var cam := Camera3D.new(); world.add_child(cam)
	cam.fov = 40
	var zc := hull_r
	cam.look_at_from_position(Vector3(4.5, 5.5, 8.0 + zc), Vector3(0, 0.4, zc - 0.4))
	cam.current = true
	await _shot("0_before")
	var hit := {"lp": Vector3(0, 0, zc), "ln": Vector3.BACK, "p": Vector3(0, 0, zc), "n": Vector3.BACK}
	var t0: float = fx.now + 0.01
	WEAP._rupture_hit(fx, target, hit, t0, (Vector3.FORWARD + Vector3.LEFT * 0.3).normalized(), 1.0, "spine", look, WW.Severity.HEAVY, 20.0)
	if mode == "multi" or mode == "overlap":
		await _multi(fx, target, look, cam, t0, zc)
		quit()
		return
	var marks := [[0.16, "1_peak"], [0.45, "2_mid"], [1.2, "3_settle"], [2.5, "4_late"]]
	for m in marks:
		while fx.now < t0 + float(m[0]):
			fx.step(1.0 / 60.0)
			await process_frame
		await _shot(m[1])
		if m[1] == "1_peak" or m[1] == "2_mid":
			# Run 3: the same moment from the side, where the jet and the spray should read leaving the wound.
			var keep := cam.global_transform
			cam.look_at_from_position(Vector3(-2.0, 3.2, 6.5 + zc), Vector3(-0.8, 0.2, zc + 0.4))
			await _shot(m[1] + "_side")
			cam.global_transform = keep
	cam.look_at_from_position(Vector3(1.2, 2.4, 3.6 + zc), Vector3(0, 0, zc))
	await _shot("5_close")
	cam.look_at_from_position(Vector3(-3.4, 1.0, 2.4 + zc), Vector3(0, 0, zc))
	await _shot("6_grazing")
	# Head on, slightly from above, like cam 26 on B16_23's flank: the bar showed across the top of the mouth.
	cam.look_at_from_position(Vector3(0.3, 1.4, 4.2 + zc), Vector3(0, 0, zc))
	await _shot("7_front")
	if mode == "death":
		cam.look_at_from_position(Vector3(4.0, 9.0, 26.0 + zc), Vector3(0, 0, 0))
		var start: float = fx.now
		fx.death("T", "blast", {"contact": Vector3(0, 0, zc)})
		var split: float = float(target.get_meta("death_split", start + 1.0))
		for m in [[0.12, "8_split"], [0.35, "9_burst"], [0.65, "10_late"], [1.6, "11_settle"]]:
			while fx.now < split + float(m[0]):
				fx.step(1.0 / 60.0)
				await process_frame
			await _shot(m[1])
			if m[1] == "9_burst":
				# Close on the torn chunks and spray leaving the upper split face.
				var keep := cam.global_transform
				cam.look_at_from_position(Vector3(-1.0, 6.5, 10.0), Vector3(-2.6, 2.6, 3.4))
				await _shot("9_burst_close")
				cam.global_transform = keep
	quit()


# Issue 3019 run 6: three heavy hits on one hull (the brief's "no two wounds alike"), then the hull from afar and a close
# crop into each wound, settled. Same stand-in hull as above.
func _multi(fx, target, look: Dictionary, cam: Camera3D, t0: float, zc: float) -> void:
	var spots := [Vector3(0, 0, zc), Vector3(-5.6, 1.1, sqrt(zc * zc - 1.21)), Vector3(5.2, -0.9, sqrt(zc * zc - 0.81))]
	if mode == "overlap":
		# Run 8 (Neon look r7, B21_11's pod): a second heavy hit lands half a mouth from the first; the two are one cavity.
		spots = [Vector3(0, 0, zc), Vector3(0.75, -0.45, sqrt(zc * zc - 0.2025))]
	for k in range(1, spots.size()):
		var p: Vector3 = spots[k]
		var nn := Vector3(0, p.y, p.z).normalized()
		var hit := {"lp": p, "ln": nn, "p": p, "n": nn}
		WEAP._rupture_hit(fx, target, hit, fx.now + 0.01, (Vector3.FORWARD + Vector3.RIGHT * 0.4 * k).normalized(), 1.0,
			"spine", look, WW.Severity.HEAVY, 20.0)
		for _f in 20:
			fx.step(1.0 / 60.0)
			await process_frame
	while fx.now < t0 + 2.6:
		fx.step(1.0 / 60.0)
		await process_frame
	cam.look_at_from_position(Vector3(0.0, 6.0, 17.0 + zc), Vector3(0, 0, zc * 0.5))
	await _shot("m0_hull")
	for k in spots.size():
		var p: Vector3 = spots[k]
		var nn := Vector3(0, p.y, p.z).normalized()
		cam.look_at_from_position(p + nn * 3.6 + Vector3(0.9, 1.4, 0.0), p)
		await _shot("m%d_close" % (k + 1))
	var p0: Vector3 = spots[0]
	var p1: Vector3 = spots[1]
	cam.look_at_from_position(p1 + Vector3(-2.4, 1.6, 1.4), p1)
	await _shot("m4_grazing")
