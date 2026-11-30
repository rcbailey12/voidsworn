extends SceneTree
# Issue 2471 before/after pictures (cloud render, not committed). Usage: -- <scene> <before|after> <out.png>
const BATTLE := preload("res://scenes/battle/battle.gd")
const BOARD := preload("res://render/board.gd")
const SV := preload("res://render/ship_view.gd")
const ALT := preload("res://render/altitude_band.gd")
const HT := preload("res://render/hull_table.gd")
const LOOK := preload("res://render/look.gd")
const THRUST := preload("res://fx/thrust_profile.gd")
const SHIPS := "/mnt/user-data/uploads/voidsworn_test/build/godot/assets/ships/"

var battle
var world: Node3D
var before := false
var _n := 0
var _glb_cache := {}


func _init() -> void:
	_run.call_deferred()


func _glb(code: String) -> Node3D:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	if doc.append_from_file(SHIPS + code + "/" + code + ".glb", st) != OK:
		push_error("no glb " + code)
		return null
	return doc.generate_scene(st) as Node3D


func _ship(fac: String, cls: String, q: int, r: int, f: int) -> SV:
	_n += 1
	var u := {"id": "s%d" % _n, "fac": fac, "cls": cls, "q": q, "r": r, "facing": f, "size": 0.9, "side": "player", "dead": false, "squadron": false}
	var sv := SV.new()
	world.add_child(sv)
	var code := HT.code_for(fac, cls)
	sv.u = u
	sv.code = code
	sv.fac = fac
	sv.tp = THRUST.of(fac)
	sv.a4 = true
	sv.L = HT.length_for(code, cls) * HT.SHIP_K if before else HT.drawn_length(code, cls)
	sv.hull_pivot = Node3D.new()
	sv.add_child(sv.hull_pivot)
	sv.hull = Node3D.new()
	sv.hull_pivot.add_child(sv.hull)
	var g := _glb(code)
	sv.hull.add_child(g)
	for m in g.find_children("*", "MeshInstance3D", true, false):
		var n := str(m.name).to_lower()
		if n.begins_with("hp_") or n.begins_with("fx_"):
			(m as Node3D).visible = false
			continue
		sv.meshes.append(m)
	sv._fit()
	sv._ring()
	sv.ring.visible = false
	sv.snap_to(battle.board.hex_world(q, r), SV.yaw_of(f))
	battle.views[u.id] = sv
	battle.VU[u.id] = u
	if before:
		# the band logic as it was on main (no rest pose)
		var y := ALT.height(u)
		var half: Vector3 = battle._flight_half(sv, battle._bank_limit(u))
		y = ALT.resting_band(sv.position, sv.cur_yaw, half, sv.hull_lift, y, battle._flight_obstacles(sv, [], half), cls in ALT.PLANE)
		sv.set_band(y)
	else:
		battle._set_rest_band(u, sv)
	sv.calm = true
	return sv


func _hexes(cells: Array, station: Array) -> void:
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for c in cells:
		var p: Vector3 = battle.board.hex_world(c[0], c[1])
		for i in 6:
			var a0 := deg_to_rad(60.0 * i + 30.0)
			var a1 := deg_to_rad(60.0 * (i + 1) + 30.0)
			im.surface_add_vertex(p + Vector3(cos(a0), 0, sin(a0)) * 9.8)
			im.surface_add_vertex(p + Vector3(cos(a1), 0, sin(a1)) * 9.8)
	im.surface_end()
	var mi := MeshInstance3D.new()
	mi.mesh = im
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.45, 0.55, 0.7)
	mi.material_override = m
	world.add_child(mi)
	for s in station:
		var fill := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 9.8
		cm.bottom_radius = 9.8
		cm.height = 0.05
		cm.radial_segments = 6
		fill.mesh = cm
		fill.rotation.y = deg_to_rad(30)
		var fm := StandardMaterial3D.new()
		fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		fm.albedo_color = Color(0.55, 0.25, 0.2, 0.5)
		fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		fill.material_override = fm
		fill.position = battle.board.hex_world(s[0], s[1]) + Vector3(0, -0.05, 0)
		world.add_child(fill)


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var scene := a[0]
	before = a[1] == "before"
	var out := a[2]
	world = Node3D.new()
	root.add_child(world)
	battle = BATTLE.new()
	battle.board = BOARD.new()
	var env := Environment.new()
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var key := DirectionalLight3D.new()
	var fill := DirectionalLight3D.new()
	world.add_child(key)
	world.add_child(fill)
	LOOK.apply(env, key, fill, {"quality": "max"})
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.02, 0.025, 0.04)
	var cells := []
	for q in range(-3, 4):
		for r in range(-3, 4):
			if absi(q + r) <= 3:
				cells.append([q, r])
	var target := Vector3.ZERO
	if scene == "station":
		battle.V = {"terrain": {"0,0": "station"}}
		_hexes(cells, [[0, 0]])
		var st := _glb("station_T2")
		var box := AABB()
		var first := true
		for m in st.find_children("*", "MeshInstance3D", true, false):
			var xf := Transform3D.IDENTITY
			var nd: Node = m
			while nd != st and nd is Node3D:
				xf = (nd as Node3D).transform * xf
				nd = nd.get_parent()
			var bb: AABB = xf * (m as MeshInstance3D).get_aabb()
			box = bb if first else box.merge(bb)
			first = false
		var k := 17.0 / maxf(box.size.x, box.size.z)
		st.scale = Vector3.ONE * k
		st.position = -box.get_center() * k + Vector3(0, 2.0, 0)
		world.add_child(st)
		_ship("voidsworn", "Dreadnought", 1, 0, 2)
		_ship("voidsworn", "Battleship", 1, -1, 3)
		_ship("voidsworn", "Cruiser", 0, -1, 4)
		_ship("voidsworn", "Carrier", -1, 0, 0)
		_ship("voidsworn", "Destroyer", -1, 1, 5)
		_ship("voidsworn", "Frigate", 0, 1, 1)
	elif scene == "ladder":
		# one Directorate ship of each class on one row, every second hex, all nose up the screen, so perspective treats
		# them alike (Ryan, Nov 30: "powerful and distinct")
		var lad := [["Frigate", -4], ["Destroyer", -2], ["Cruiser", 0], ["Battleship", 2], ["Super-dreadnought", 4]]
		var lc := []
		for e in lad:
			lc.append([e[1], 0])
		_hexes(lc, [])
		for e in lad:
			var sv := _ship("hegemony", e[0], e[1], 0, 0)
			sv.snap_to(battle.board.hex_world(e[1], 0), deg_to_rad(90.0))
			sv.set_band(0.0)
			print("LADDER %s %.2f" % [e[0], sv.L])
		target = Vector3.ZERO
	else:
		_hexes(cells, [])
		_ship("hegemony", "Super-dreadnought", 0, 0, 0)
		_ship("voidsworn", "Dreadnought", 1, 0, 3)
		target = battle.board.hex_world(0.5, 0)
	for sv in battle.views.values():
		(sv as SV)._step_motion(1.0 / 60.0)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	var b := 0.98
	var r := 170.0
	cam.position = target + Vector3(0, r * cos(b), r * sin(b))
	cam.look_at(target, Vector3.UP)
	cam.current = true
	for i in 8:
		await process_frame
	for sv in battle.views.values():
		var lp := cam.unproject_position((sv as SV).global_position)
		print("LABEL %s %d %d %.2f" % [(sv as SV).u.cls, int(lp.x), int(lp.y), (sv as SV).L])
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(out)
	print("saved ", out)
	quit()
