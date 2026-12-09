extends SceneTree
# Issue 3139 run 3 (Neon look 3139r2): headless numbers for the fixes the cloud can prove, on the stand-in box hull the
# size of H10_23 (Battleship, hegemony). Run once in a main worktree and once in the head; compare the two logs.
#   godot --headless --path <tree>/godot --script <abs path>/r3_probe.gd -- [faction]
# Prints R3P lines: the shared random sequence's draw count by time (wreck spins and chips roll from it), each gas card
# (time from the kill, hull-local root, density, tint, Meridian mist or not), each split bar's ends against the hull box,
# and the turn of every physics piece one second after the split.

const FX := preload("res://fx/fx.gd")

var fx: FX
var s
var stage := 0
var t_kill := 0.0
var t_split := -1.0
var shadow := RandomNumberGenerator.new()
var draws := 0
var seen := {}
var marks := [0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0]
var spins_done := false


func _init() -> void:
	process_frame.connect(_setup, CONNECT_ONE_SHOT)


func _setup() -> void:
	var args := OS.get_cmdline_user_args()
	var faction: String = args[0] if args.size() > 0 else "hegemony"
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 50, 34)
	cam.look_at(Vector3.ZERO)
	cam.current = true
	fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"camera": cam, "quality": "high", "unit": 1.0, "reduce_flashing": false, "shake": 0.0, "seed": 3139})
	fx.dstate["physics_on"] = true
	var ship := Node3D.new()
	world.add_child(ship)
	var hull := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(21, 3.7, 6)
	mesh.subdivide_width = 19
	mesh.subdivide_height = 3
	mesh.subdivide_depth = 5
	hull.mesh = mesh
	ship.add_child(hull)
	fx.add_ship("k", ship, {"cls": "Battleship", "faction": faction, "size": 1.0})
	s = fx.ship("k")
	process_frame.connect(_tick)


func _count() -> void:
	var guard := 0
	while shadow.state != fx.rng.state and guard < 200000:
		shadow.randf()
		draws += 1
		guard += 1


func _tick() -> void:
	if stage == 0:
		fx.step(1.0 / 60.0)
		if not (s.get_meta("cut_job", {}) as Dictionary).get("built", false): return
		shadow.seed = 1
		shadow.state = fx.rng.state
		fx.death("k", "blast")
		t_kill = fx.now
		stage = 1
		_count()
		print("R3P draws_at_kill %d" % draws)
		return
	fx.step(1.0 / 60.0)
	_count()
	var age: float = fx.now - t_kill
	if t_split < 0.0 and s.has_meta("death_hidden"):
		t_split = fx.now
		print("R3P split_at %.3f draws %d" % [age, draws])
	_scan(age)
	if not marks.is_empty() and age >= float(marks[0]):
		print("R3P draws_by %.1f %d" % [float(marks[0]), draws])
		marks.pop_front()
	if t_split >= 0.0 and not spins_done and fx.now - t_split >= 1.0:
		spins_done = true
		var rows := []
		for n in _all(fx.phys_root):
			if n is RigidBody3D:
				rows.append("%s %s" % [n.name, str((n as RigidBody3D).angular_velocity.snapped(Vector3.ONE * 0.001))])
		rows.sort()
		print("R3P spins %d at %.3f speed %.3f core_at %.3f" % [rows.size(), fx.now - t_kill, fx.anim_speed(), fx.death_core_at("k") - t_kill])
		for r in rows: print("R3P spin %s" % r)
	if age > 6.0:
		print("R3P end draws %d" % draws)
		quit()


func _all(n: Node) -> Array:
	var out := [n]
	for c in n.get_children(): out.append_array(_all(c))
	return out


func _scan(age: float) -> void:
	var inv: Transform3D = s.xf().affine_inverse()
	for n in fx.get_children():
		if not (n is MeshInstance3D) or not n.visible: continue
		var key := n.get_instance_id() * 1000 + int(n.get_meta("pic_gen", 0))
		if seen.has(key): continue
		var kind := str(n.get_meta("fx_picture_kind", ""))
		var m := (n as MeshInstance3D).material_override as ShaderMaterial
		if m == null: continue
		if kind == "gas":
			seen[key] = true
			var root_l: Vector3 = inv * (n.get_meta("gas_root", (n as Node3D).global_position) as Vector3)
			print("R3P gas t=%.2f root=%s density=%.3f tint=%s mist=%s" % [age, str(root_l.snapped(Vector3.ONE * 0.01)),
				float(m.get_shader_parameter("density")), str(m.get_shader_parameter("colour_sheath")), n.has_meta("meridian_mist")])
		elif String(n.name) == "meridian_gap_flash":
			seen[key] = true
			var fr: Transform3D = n.get_meta("spawn_frame", s.xf())
			var al: Vector3 = m.get_shader_parameter("along")
			var hl := float(m.get_shader_parameter("half_len"))
			var bx: AABB = s.hull.box
			var out := 0.0
			var ends := []
			for e in [-1.0, 1.0]:
				var q: Vector3 = fr.affine_inverse() * ((n as Node3D).global_position + al * hl * e)
				ends.append(q.snapped(Vector3.ONE * 0.01))
				out = maxf(out, maxf(maxf(bx.position.x - q.x, q.x - bx.end.x), maxf(bx.position.z - q.z, q.z - bx.end.z)))
			print("R3P bar t=%.2f half=%.2f ends=%s box=%s out=%.3f lift=%.2f" % [age, hl, str(ends), str(bx), maxf(out, 0.0),
				float(m.get_shader_parameter("lift"))])
