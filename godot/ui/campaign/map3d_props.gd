extends RefCounted
# Stop objects at full finish for the 3D sector map (G3, R51 round 2; Ryan: "the actual icons still look kind of low
# poly, especially compared to the background"). Built procedurally in Godot, no downloads: an orbital station (spindle,
# habitat ring on spokes, docking arms, solar arrays, heat radiators, an antenna array, running lights), construction
# gantries, a dock frame with work lights, a repair tender's arms and its drones, and asteroids with real displaced
# meshes and craters. Every part carries panel plating, seams, grit and lit windows in its lighting (map3d_shaders.gd
# HULL, SOLAR, RADIATOR, ROCK_HI). Space ships, not naval ships (CLAUDE.md): antenna arrays and heat radiators, no masts
# or funnels. Presentation only; randomness is the map's own generator.

const WR := preload("res://world/world_rocks.gd")
const Podium := preload("res://ui/campaign/flagship_podium.gd")
const ShaderKeep := preload("res://render/shader_keep.gd")
const ROCK_TINTS := [Color(0.24, 0.20, 0.17), Color(0.18, 0.19, 0.21), Color(0.24, 0.27, 0.31)]
const ROCK_NAMES_HI := ["scan_01_lo", "scan_02_lo", "scan_03_lo", "scan_05_lo", "frag_01_lo", "shard_01_lo"]
const ROCK_NAMES_LO := ["scan_01_lo", "scan_02_lo", "scan_03_lo", "frag_00_lo", "slab_01_lo", "shard_01_lo"]
const ROCK_NAMES_LANDMARK := ["scan_01_lo", "scan_03_lo", "scan_02", "scan_04_lo", "scan_05_lo", "frag_01_lo"]
const ROCK_NAMES_FRONTIER := [
	"scan_01_lo", "scan_02_lo", "scan_03_lo", "scan_04_lo", "scan_05_lo", "binary_01_lo",
	"frag_01_lo", "frag_03_lo", "rubble_02_lo", "shard_01_lo", "shard_02_lo", "slab_01_lo",
]

var sys                       # map3d_system.gd (materials, glows, the map's random generator)
var q := 1.0                  # 1 high, 0 low
var blinkers: Array = []      # [glow mesh, phase, period] running lights that blink (map3d animates them)
var growth: Array[BaseMaterial3D] = []
static var _rock_cache := {}

# Issue 1204: drop what this script's statics hold before the engine shuts down (render/static_caches.gd calls it at quit)
static func clear_static() -> void:
	_rock_cache.clear()
	_unit_box = null

func _init(system) -> void:
	sys = system; q = system.q

func caster(n: GeometryInstance3D) -> GeometryInstance3D:   # High: parts cast soft shadows from the Hollow Sun
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if q > 0.5 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return n
func hull_mat(base: Color, accent: Color, scale: float = 3.0, windows: float = 0.12, metal: float = 0.6) -> ShaderMaterial:
	return sys.mat("HULL", {"base": base, "accent": accent, "scale": scale, "windows": windows, "metal": metal})
func cyl(r0: float, h: float, r1: float = -1.0, seg: int = 28) -> CylinderMesh:
	var c = CylinderMesh.new(); c.top_radius = r0; c.bottom_radius = r1 if r1 >= 0.0 else r0; c.height = h
	c.radial_segments = seg if q > 0.5 else max(8, seg / 2); c.rings = 1; return c
func box(x: float, y: float, z: float) -> BoxMesh:
	var b = BoxMesh.new(); b.size = Vector3(x, y, z); return b
func part(parent: Node3D, mesh: Mesh, m: Material, pos: Vector3 = Vector3.ZERO, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var n = MeshInstance3D.new(); n.mesh = mesh; n.material_override = m; n.position = pos; n.rotation_degrees = rot_deg
	caster(n); parent.add_child(n); return n
# a straight member from a to b (a box of width w)
func beam(parent: Node3D, a: Vector3, b: Vector3, w: float, m: Material) -> MeshInstance3D:
	var d = b - a; var L = d.length()
	var n = part(parent, box(w, w, max(0.01, L)), m, (a + b) * 0.5)
	if L > 0.001:   # local frame: -Z of the box along the member (look_at would work in global space)
		var up = Vector3.UP if abs(d.normalized().dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
		n.transform = Transform3D(Basis.looking_at(d.normalized(), up), (a + b) * 0.5)
	return n
# Four rails a square of side w apart, braced by diagonals every bay.
static var _unit_box: BoxMesh = null
func truss(parent: Node3D, a: Vector3, b: Vector3, w: float, m: Material, bays: int = -1) -> void:
	var transforms: Array[Transform3D] = []
	_append_truss(transforms, a, b, w, bays)
	_flush_trusses(parent, m, transforms)

func _append_truss(transforms: Array[Transform3D], a: Vector3, b: Vector3, w: float, bays := -1) -> void:
	var d = b - a; var L = d.length()
	if L < 0.01: return
	var ax = d / L; var up = Vector3.UP if abs(ax.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var s1 = ax.cross(up).normalized() * w * 0.5; var s2 = ax.cross(s1).normalized() * w * 0.5
	var corners = [s1 + s2, s1 - s2, -s1 - s2, -s1 + s2]
	var rw = max(0.04, w * 0.16)
	var bars = []   # [from, to, width]
	for cn in corners: bars.append([a + cn, b + cn, rw])
	var nb = bays if bays > 0 else max(1, int(round(L / (w * 1.4))))
	if q < 0.5: nb = max(1, nb / 2)
	for i in nb:
		var p0 = a + d * (float(i) / nb); var p1 = a + d * (float(i + 1) / nb)
		for k in 4: bars.append([p0 + corners[k], p1 + corners[(k + 1) % 4], rw * 0.6])
	for i in bars.size():
		var bd = bars[i][1] - bars[i][0]; var bl = bd.length()
		var bu = Vector3.UP if abs(bd.normalized().dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
		transforms.append(Transform3D(Basis.looking_at(bd.normalized(), bu) * Basis.from_scale(Vector3(bars[i][2], bars[i][2], bl)), (bars[i][0] + bars[i][1]) * 0.5))

func _flush_trusses(parent: Node3D, m: Material, transforms: Array[Transform3D]) -> void:
	if transforms.is_empty(): return
	if _unit_box == null: _unit_box = box(1, 1, 1)
	var mm = MultiMesh.new(); mm.transform_format = MultiMesh.TRANSFORM_3D; mm.mesh = _unit_box; mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
	var n = MultiMeshInstance3D.new(); n.multimesh = mm; n.material_override = m; caster(n); parent.add_child(n)
	# The dummy renderer cannot read back instance transforms.
	if DisplayServer.get_name() == "headless": n.set_meta("truss_xforms", transforms)

func update_blinkers(time: float, steady: bool) -> void:
	for vein in growth:
		var breath := 1.0 if steady else 1.0 + 0.24 * sin(time * 1.6)
		vein.emission_energy_multiplier = float(vein.get_meta("growth_gain")) * breath
	for b in blinkers:
		if not is_instance_valid(b[0]): continue
		var material: ShaderMaterial = b[0].material_override
		var gain := 0.25
		if not steady:
			var phase := fmod(time + b[1], b[2]) / float(b[2])
			gain += 1.6 * exp(-phase * 9.0)
		material.set_shader_parameter("gain", gain * float(material.get_meta("dimk", 1.0)))

func light(parent: Node3D, pos: Vector3, col: Color, size: float = 0.5, blink: bool = false) -> MeshInstance3D:
	var g = sys.glow(parent, col, size, pos, 2.2, 1.6)
	if blink: blinkers.append([g, sys.rng.randf() * TAU, sys.rng.randf_range(1.4, 2.6)])
	return g
func spot(parent: Node3D, pos: Vector3, target: Vector3, col: Color, energy: float = 3.0, rng: float = 6.0) -> void:   # a work floodlight
	var s = SpotLight3D.new(); s.light_color = col; s.light_energy = energy * maxf(0.75, float(sys.approach["local_fill"])) * 1.35; s.spot_range = maxf(rng, 8.0); s.spot_angle = 36.0; s.spot_attenuation = 0.75
	s.shadow_enabled = false; parent.add_child(s)
	var dv = target - pos
	s.transform = Transform3D(Basis.looking_at(dv.normalized(), Vector3.UP if abs(dv.normalized().y) < 0.95 else Vector3.RIGHT) if dv.length() > 0.01 else Basis(), pos)
	light(parent, pos, col, 0.55)

# ---------------------------------------------------------------- the orbital station (about 7 units across)
func station(parent: Node3D, base: Color, accent: Color) -> Node3D:
	var root = Node3D.new(); parent.add_child(root)
	var hm = hull_mat(base, accent, 1.2, 0.12, 0.3)
	var hm2 = hull_mat(base.darkened(0.15), accent, 1.8, 0.04, 0.4)
	# the spindle and its modules
	part(root, cyl(0.3, 4.6), hm2)
	part(root, cyl(0.62, 0.8), hm, Vector3(0, 1.05, 0)); part(root, cyl(0.55, 0.6), hm, Vector3(0, -0.55, 0))
	part(root, sys.sphere(0.72, 32, 16), hm, Vector3(0, 0.3, 0))
	part(root, cyl(0.38, 0.5, 0.62), hm2, Vector3(0, 1.7, 0)); part(root, cyl(0.62, 0.5, 0.38), hm2, Vector3(0, -1.1, 0))
	# the habitat ring on four spokes
	var ring = Node3D.new(); ring.name = "ring"; ring.position = Vector3(0, 0.3, 0); root.add_child(ring)
	var t = TorusMesh.new(); t.inner_radius = 2.05; t.outer_radius = 2.45; t.rings = 96 if q > 0.5 else 48; t.ring_segments = 18 if q > 0.5 else 10
	part(ring, t, hull_mat(base, accent, 1.6, 0.2, 0.3))
	# greebles on the ring: small boxes (vents, hatches, conduit blocks) scattered over its outer face
	var gitems = []
	for i in (70 if q > 0.5 else 24):
		var ga = sys.rng.randf() * TAU; var gv = sys.rng.randf_range(-0.9, 0.9)
		var gp = Vector3(cos(ga) * (2.25 + 0.2 * cos(gv)), 0.2 * sin(gv), sin(ga) * (2.25 + 0.2 * cos(gv)))
		var gb = Basis(Vector3.UP, -ga) * Basis.from_scale(Vector3(sys.rng.randf_range(0.06, 0.16), sys.rng.randf_range(0.04, 0.08), sys.rng.randf_range(0.08, 0.24)))
		gitems.append([Transform3D(gb, gp), 0.0])
	caster(sys.scatter(ring, box(1, 1, 1), hull_mat(base.darkened(0.25), accent, 6.0, 0.0, 0.5), gitems))
	for i in 4:
		var a = i * TAU / 4.0 + TAU / 8.0
		beam(ring, Vector3(cos(a) * 0.7, 0, sin(a) * 0.7), Vector3(cos(a) * 2.1, 0, sin(a) * 2.1), 0.14, hm2)
		part(ring, box(0.5, 0.34, 0.5), hm, Vector3(cos(a) * 2.25, 0, sin(a) * 2.25), Vector3(0, -rad_to_deg(a), 0))   # ring modules
		light(ring, Vector3(cos(a) * 2.5, 0.12, sin(a) * 2.5), Color(1.0, 0.75, 0.4), 0.35, true)
	# docking arms at the top with their ports
	for i in 3:
		var a = i * TAU / 3.0
		var tip = Vector3(cos(a) * 1.5, 1.95, sin(a) * 1.5)
		beam(root, Vector3(0, 1.9, 0), tip, 0.12, hm2)
		part(root, cyl(0.16, 0.34), hm, tip + Vector3(0, 0.08, 0))
		light(root, tip + Vector3(0, 0.3, 0), Color(0.6, 0.85, 1.0), 0.32, true)
	# the antenna array on top (not a mast: a sensor spine with a dish and a sensor ring)
	part(root, cyl(0.035, 1.3), hm2, Vector3(0, 2.75, 0))
	part(root, cyl(0.42, 0.14, 0.06, 32), hm, Vector3(0, 2.45, 0), Vector3(180, 0, 0))
	light(root, Vector3(0, 3.45, 0), Color(1, 1, 1), 0.5, true)
	# solar arrays below on a truss, heat radiators between
	var y = -1.75
	truss(root, Vector3(-3.4, y, 0), Vector3(3.4, y, 0), 0.3, hm2)
	var sm = sys.mat("SOLAR")
	for sx in [-1.0, 1.0]:
		for k in 2:
			var cx = sx * (1.3 + k * 1.15)
			for sz in [-1.0, 1.0]:
				var pn = MeshInstance3D.new(); var pm = PlaneMesh.new(); pm.size = Vector2(1.05, 0.75); pn.mesh = pm; pn.material_override = sm
				pn.position = Vector3(cx, y, sz * 0.52); pn.rotation_degrees = Vector3(0, 0, 0); caster(pn); root.add_child(pn)
				var back = MeshInstance3D.new(); back.mesh = pm; back.material_override = hm2; back.position = pn.position + Vector3(0, -0.02, 0); back.rotation_degrees = Vector3(180, 0, 0); root.add_child(back)
		light(root, Vector3(sx * 3.5, y, 0), Color(1.0, 0.25, 0.2) if sx < 0 else Color(0.3, 1.0, 0.4), 0.42, true)
	var rm = sys.mat("RADIATOR", {"gain": 0.8})
	for sx in [-1.0, 1.0]:
		var rp = MeshInstance3D.new(); var rq = QuadMesh.new(); rq.size = Vector2(1.3, 0.9); rp.mesh = rq; rp.material_override = rm
		rp.position = Vector3(sx * 0.75, -0.55, 0); rp.rotation_degrees = Vector3(0, 90, 0); caster(rp); root.add_child(rp)
		var rp2 = MeshInstance3D.new(); rp2.mesh = rq; rp2.material_override = rm; rp2.position = rp.position; rp2.rotation_degrees = Vector3(0, -90, 0); root.add_child(rp2)
	return root

# ---------------------------------------------------------------- construction gantry (a slipway frame round a hull)
func shipyard(parent: Node3D, fac: String, length: float, occupied: bool) -> Node3D:
	var preset := Podium.bay_preset_for(fac)
	var kind: String = preset["kit"]
	var yard := Node3D.new()
	yard.name = "MapShipyard"
	yard.set_meta("bay_kit_id", kind)
	yard.set_meta("yard_variant", preset["variant"])
	parent.add_child(yard)
	var kit := Podium._bay_kit(fac)
	var batches := {}
	var end := length * 0.46
	match kind:
		"industrial":
			_industrial_berth(yard, batches, end, preset)
		"chorus":
			_brood_cradle(batches, end)
			_bay_lights(yard, Color("#ffe39b"), Color("#c5db75"), 9.0, 6.0)
		"eclipse":
			_monolith_dock(kit, batches, end)
			_bay_lights(yard, Color("#d4c3ff"), Color("#b1dcff"), 10.0, 8.0)
		"glasswright":
			_prism_kiln(kit, batches, end)
			_bay_lights(yard, Color("#ffdfa0"), Color("#79f2ff"), 3.8, 3.0)
	Podium._bay_flush_batches(yard, kit, batches)
	_finish_bay(yard, kind, preset["variant"])

	# Match gantry's five beacon phase/period pairs and one random trolley position.
	if kind != "industrial":
		for i in 10: sys.rng.randf()
	sys.rng.randf()
	var count := 6 if q > 0.5 else 3
	if kind == "industrial" and occupied:
		sparks(yard, Vector3(0, 1.5, 0), 1.8, count)
	else:
		for i in count * 6: sys.rng.randf()
	return yard

# The two towers and side gallery define the old gantry's projected pick area.
# Transform them separately so empty corners between them don't enlarge it.
static func gantry_bounds(xf: Transform3D, length: float) -> AABB:
	var towers := AABB(Vector3(-length * 0.5 - 0.8, 0, -1.9), Vector3(length + 1.6, 3.3, 0.8))
	var gallery := AABB(Vector3(-length * 0.25, 1.29, 1.575), Vector3(length * 0.5, 0.5, 0.55))
	return (xf * towers).merge(xf * gallery)

# The podium's span helper tiles centred, unit-length members along local -Z.
# Only its batch path is needed here. All parts flush together after assembly.
func _span(b: Dictionary, part_name: String, a: Vector3, z: Vector3, width: float, pieces: int) -> void:
	Podium._bay_span(null, {}, part_name, a, z, width, 0.26, pieces, b)

func _boom(b: Dictionary, part_name: String, a: Vector3, tip: Vector3, thickness: float) -> void:
	var reach := tip - a
	Podium._bay_batch_add(b, part_name, a, Vector3(thickness, thickness, reach.length()),
		Basis.looking_at(reach, Vector3.UP))

func _industrial_berth(yard: Node3D, b: Dictionary, end: float, preset: Dictionary) -> void:
	var variant: String = preset["variant"]
	var naval := variant == "meridian"
	var salvage := variant == "hullbreakers"
	var top := 3.0 if naval else 3.35
	var rear := -1.65
	var amber: Color = preset.get("beacon_amber", Color("#ffac39"))
	var red: Color = preset.get("beacon_red", Color("#ff4931"))
	var sections := 6 if q > 0.5 else 3
	for side: float in [-1.0, 1.0]:
		var x := side * end
		var rail := side * (1.25 if naval else 0.92)
		_span(b, "bay_keel_rail", Vector3(-end, 0.24, rail), Vector3(end, 0.24, rail), 0.26, sections)
		_span(b, "bay_orbital_brace", Vector3(x, 0.24, rear), Vector3(x, 0.24, 1.42), 0.29, 3)
		var aft := Vector3(x, top, rear)
		var fore := Vector3(x, top, 1.32)
		if variant == "sunward":
			Podium._bay_batch_add(b, "bay_control_tower", Vector3(x, 1.92, rear), Vector3(1, 0.94, 1))
			# A pitched clerestory on the far side and two free-standing flying ribs.
			_span(b, "bay_truss_unit", aft, Vector3(0, 4.08, rear), 0.29, 3)
			_boom(b, "bay_umbilical_arm", aft, Vector3(x, 1.62, 1.1), 1.05)
			for i in 3:
				var t := (i + 0.5) / 3.0
				Podium._bay_batch_add(b, "bay_roof_plate", aft.lerp(Vector3(0, 4.08, rear), t) + Vector3(0, 0.14, 0.29),
					Vector3(1, 1, 1.22), Basis(Vector3.BACK, -side * atan(0.73 / end)))
		else:
			_span(b, "bay_truss_unit", Vector3(x, 0.24, rear), aft, 0.22 if naval else 0.35, 3)
		if naval:
			_span(b, "bay_truss_unit", Vector3(x, 0.24, 1.32), fore, 0.18, 3)
			var rail_z := -0.73 if side < 0.0 else -0.32
			_span(b, "bay_keel_rail", Vector3(-end, top, rail_z), Vector3(end, top, rail_z), 0.16, sections)
			for i in sections:
				Podium._bay_batch_add(b, "bay_walkway_panel", Vector3(end * ((2.0 * i + 1.0) / sections - 1.0), 0.41, rail),
					Vector3(2.0 * end / sections, 1, 0.69))
		elif salvage:
			var claw := Vector3(x, top, 0.74 if side < 0 else -0.32)
			_boom(b, "bay_umbilical_arm", claw, Vector3(x, 1.2 if side < 0 else 2.02, 1.31), 1.1)
		_span(b, "bay_truss_unit", aft, fore, 0.19 if naval else 0.26, 3)
		for joint: Vector3 in [aft, fore]:
			Podium._bay_batch_add(b, "bay_truss_joint", joint)
			Podium._bay_batch_add(b, "bay_mooring_pylon", Vector3(x, 0.36, joint.z),
				Vector3.ONE * (0.85 if naval else 0.98), Basis(Vector3.UP, PI if joint.z < 0 else 0.0))
			var lamp := joint - Vector3(0, 0.23, 0)
			var target := Vector3(0, 1.8, 0)
			Podium._bay_batch_add(b, "bay_floodlight", lamp, Vector3.ONE, Basis.looking_at(target - lamp))
			spot(yard, lamp, target, preset["spot_color"], 3.2, 7.0)
		var beacon := Vector3(x, 4.12, rear) if variant == "sunward" else aft + Vector3.UP * 0.26
		Podium._bay_batch_add(b, "bay_beacon_red", beacon)
		light(yard, beacon, red, 0.42, true)
	if salvage:
		# Keep both the workshop and the hanging carriage behind the Cruiser.
		Podium._bay_batch_add(b, "bay_service_module", Vector3(-1.21, 1.65, rear - 0.14))
		Podium._bay_batch_add(b, "bay_welder_gantry", Vector3(-1.35, top, rear - 0.27), Vector3(1.55, 1.5, 0.94))
		_span(b, "bay_truss_unit", Vector3(-end, 1.3, rear), Vector3(end, 1.3, rear), 0.28, sections)
		_boom(b, "bay_umbilical_arm", Vector3(-1.35, top - 0.76, rear), Vector3(0.4, 1.48, rear), 0.98)
	_span(b, "bay_orbital_brace", Vector3(-end, top, rear), Vector3(end, top, rear), 0.26, sections)
	for x: float in [-end, 0.0, end]:
		var p := Vector3(x, top + 0.2, 1.32)
		if x == 0.0: p = Vector3(0, 4.31 if variant == "sunward" else top + 0.2, rear)
		Podium._bay_batch_add(b, "bay_beacon_amber", p)
		light(yard, p, amber, 0.38, true)

func _brood_cradle(b: Dictionary, end: float) -> void:
	# Swept ribs fold into two roots. Keep the middle pair slender and offset so
	# the Cruiser's face stays visible through the wider forward opening.
	for side: float in [-1.0, 1.0]:
		var turn := Basis(Vector3.UP, -side * PI * 0.5)
		var root := Vector3(-1.55, 0.04, side * 1.56)
		Podium._bay_batch_add(b, "chorus_cradle_rib", Vector3(root.x, 1.83, side * 2.26),
			Vector3(0.38, 0.81, 0.68), turn)
		Podium._bay_batch_add(b, "chorus_root_node", root)
		for x: float in [-end, end]:
			Podium._bay_batch_add(b, "chorus_cradle_rib", Vector3(x, 1.83, side * 2.05),
				Vector3(0.78, 0.81, 1.06), turn)
			var foot := Vector3(x, 0.04, side * 0.67)
			Podium._bay_batch_add(b, "chorus_root_node", foot)
			_span(b, "chorus_spine_segment", foot, root, 0.27, 2 if x < 0 else 4)
			Podium._bay_batch_add(b, "chorus_spore_lantern", Vector3(x, 3.57, side * 0.77), Vector3.ONE * 1.35)
		var shoulder := Vector3(side * end, 3.47, -1.9)
		Podium._bay_batch_add(b, "chorus_brood_pillar", Vector3(side * end, 1.7, -2.02), Vector3(0.82, 0.86, 0.82))
		Podium._bay_batch_add(b, "chorus_spore_lantern", shoulder + Vector3.UP * 0.17, Vector3.ONE * 1.55)
		_boom(b, "chorus_feeder_tendril", shoulder, Vector3(side * 1.02, 2.3, -1.86), 1.08)
		Podium._bay_batch_add(b, "chorus_overhead_arch", Vector3(0, 3.53, -1.88 if side < 0.0 else -0.79),
			Vector3(end / 3.0, 1, 1))
		Podium._bay_batch_add(b, "chorus_canopy_frond", Vector3(side * 1.55, 3.63, -1.12),
			Vector3(1.1, 1, 1.26), Basis(Vector3.UP, PI * 0.5))
		Podium._bay_batch_add(b, "chorus_root_node", Vector3(root.x, 3.58, root.z))

# These fittings run down local -Z, with a socket protruding behind the origin.
# Fit the full authored interval (including both caps) to the support centres.
func _tether(kit: Dictionary, b: Dictionary, part_name: String, end: float, y: float, z: float) -> void:
	if not kit.has(part_name): return
	var entry = kit[part_name]
	if not entry is Dictionary: return
	var mesh := entry.get("mesh") as Mesh
	if mesh == null: return
	var bounds := mesh.get_aabb()
	if bounds.size.z <= 1e-5: return
	var stretch := 2.0 * end / bounds.size.z
	var origin_x := bounds.get_center().z * stretch
	Podium._bay_batch_add(b, part_name, Vector3(origin_x, y, z), Vector3(0.28, 0.28, stretch),
		Basis(Vector3.UP, -PI * 0.5))

func _monolith_dock(kit: Dictionary, b: Dictionary, end: float) -> void:
	for side: float in [-1.0, 1.0]:
		var turn := Basis(Vector3.UP, -side * PI * 0.5)
		var z := side * 1.87
		for x: float in [-end, end]:
			Podium._bay_batch_add(b, "eclipse_monolith_pillar", Vector3(x, 1.67, z),
				Vector3(0.84, 0.82, 0.62), turn)
			Podium._bay_batch_add(b, "eclipse_phase_beacon", Vector3(x, 3.49, z), Vector3.ONE * 1.3)
			Podium._bay_batch_add(b, "eclipse_phase_arc", Vector3(x, 1.68, side * 1.57),
				Vector3(0.95, 0.76, 1.1), turn)
			Podium._bay_batch_add(b, "eclipse_grav_pylon", Vector3(x, 0.12, side * 0.48),
				Vector3.ONE, turn)
		Podium._bay_batch_add(b, "eclipse_overhead_ring", Vector3(side * end, 3.22, 0),
			Vector3(0.63, 1, 1), turn)
		_span(b, "eclipse_spine_bar", Vector3(-end, 0.17, z), Vector3(end, 0.17, z), 0.23, 4)
		_tether(kit, b, "eclipse_tether_emitter", end, 2.96, z)

func _prism_kiln(kit: Dictionary, b: Dictionary, end: float) -> void:
	for side: float in [-1.0, 1.0]:
		var turn := Basis(Vector3.UP, -side * PI * 0.5)
		for x: float in [-end, end]:
			Podium._bay_batch_add(b, "glass_kiln_arch", Vector3(x, 1.67, side * 1.55),
				Vector3(1.04, 0.74, 1.25), turn)
			Podium._bay_batch_add(b, "glass_kiln_pylon", Vector3(x, 0.14, side * 0.72), Vector3.ONE, turn)
			Podium._bay_batch_add(b, "glass_kiln_lamp", Vector3(x, 0.62, side * 0.62), Vector3.ONE, turn)
		_span(b, "glass_prism_rib", Vector3(-end, 0.16, side * 0.72), Vector3(end, 0.16, side * 0.72), 0.24, 4)
		_span(b, "glass_prism_rib", Vector3(side * end, 0.16, -0.72), Vector3(side * end, 0.16, 0.72), 0.23, 2)
		var apex := Vector3(side * end, 3.18, 0)
		Podium._bay_batch_add(b, "glass_lens_node", apex)
		Podium._bay_batch_add(b, "glass_canopy_lens", apex, Vector3(0.68, 1, 1.14))
		Podium._bay_batch_add(b, "glass_refraction_beacon", apex + Vector3.UP * 0.24, Vector3.ONE * 1.28)
		# At local y=1.40 the curved wall spans x=-0.454..-0.070.
		# After the quarter turn its centre is at |z|=1.55 - 0.262 * 1.04.
		_tether(kit, b, "glass_filament_tether", end, 1.67 + 1.4 * 0.74, side * (1.55 - 0.262 * 1.04))

# Replace the generic stop lights with a front key and a grazing rear light.
# Keep a floor on internal illumination even in the last, sunlit sector.
func _bay_lights(yard: Node3D, key: Color, rim: Color, energy: float, edge: float) -> void:
	for front in [true, false]:
		var lamp := OmniLight3D.new()
		lamp.position = Vector3(1.4, 4.25, 4.1) if front else Vector3(-2.3, 3.65, -3.8)
		lamp.light_color = key if front else rim
		lamp.light_energy = (energy if front else edge) * lerpf(0.85, 1.25, float(sys.approach["local_fill"]))
		lamp.omni_range = 14.0
		lamp.omni_attenuation = 0.85
		lamp.shadow_enabled = false
		yard.add_child(lamp)

func _finish_bay(yard: Node3D, kind: String, variant: String) -> void:
	# The cached kit already carries the podium's faction mood. Copy only the
	# parts we placed before map tint, tier dimming or growth can touch them.
	var emissions := []
	for batch in yard.get_children():
		if not batch is MultiMeshInstance3D: continue
		caster(batch)
		var mesh := batch.multimesh.mesh.duplicate() as Mesh
		batch.multimesh.mesh = mesh
		var guide := batch.name.begins_with("glass_filament") or batch.name.begins_with("eclipse_tether")
		for i in mesh.get_surface_count():
			var mat := Podium.Look.hull_copy(mesh.surface_get_material(i) as BaseMaterial3D)
			if mat == null: continue
			if kind in ["chorus", "glasswright"]: mat.metallic = 0.0
			if guide:
				mat.albedo_color = Color("#ffbc53") if kind == "glasswright" else Color("#9871ff")
				mat.emission_enabled = true
				mat.emission = mat.albedo_color
				mat.emission_energy_multiplier = 1.6
			elif kind == "chorus" and mat.emission_enabled:
				mat.emission = Color("#cbd95f") if mat.resource_name.begins_with("chorus_bio_olive") else Color("#ffb542")
				mat.emission_energy_multiplier = 2.1
			elif not mat.emission_enabled:
				# Preserve the baked plate textures and wear. Lift dark facets for
				# the map's low ambient light and distinguish the three foundries.
				match variant:
					"hullbreakers": Podium._tint_linear_albedo(mat, Color(1.55, 0.62, 0.29))
					"meridian": Podium._tint_linear_albedo(mat, Color(1.36, 1.56, 1.76))
					"sunward": Podium._tint_linear_albedo(mat, Color(1.23, 1.04, 0.81))
					"eclipse":
						mat.metallic = minf(mat.metallic, 0.54)
						Podium._tint_linear_albedo(mat, Color(1.65, 1.58, 2.0))
					"chorus": Podium._tint_linear_albedo(mat, Color(1.68, 1.63, 1.25))
			if mat.emission_enabled:
				emissions.append(mat)
				if kind == "chorus":
					mat.set_meta("growth_gain", mat.emission_energy_multiplier)
					growth.append(mat)
			mesh.surface_set_material(i, mat)
	yard.set_meta("yard_emissions", emissions)

func gantry(parent: Node3D, L: float, H: float, W: float, base: Color, accent: Color, preset := {}) -> Node3D:
	var root = Node3D.new(); parent.add_child(root)
	var gm = hull_mat(base, accent, 5.0, 0.0, 0.55)
	# One local batch: all spans share the unit box, gm, quality and caster mode.
	var bars: Array[Transform3D] = []
	var bays = 4 if q > 0.5 else 2
	for i in bays + 1:
		var x = -L * 0.5 + L * float(i) / bays
		_append_truss(bars, Vector3(x, 0, -W * 0.5), Vector3(x, H, -W * 0.5), 0.28, 3)
		_append_truss(bars, Vector3(x, 0, W * 0.5), Vector3(x, H, W * 0.5), 0.28, 3)
		_append_truss(bars, Vector3(x, H, -W * 0.5), Vector3(x, H, W * 0.5), 0.28, 3)
	for y in [H, 0.0]:
		for z in [-W * 0.5, W * 0.5]:
			_append_truss(bars, Vector3(-L * 0.5, y, z), Vector3(L * 0.5, y, z), 0.28)
	_flush_trusses(root, gm, bars)
	# solid structure so the yard reads as a built facility, not a wireframe: a plated cradle under the hull, a control
	# tower with lit windows at each end, a service module along one side, plating going onto the frame
	var pm = hull_mat(base.lerp(Color(0.55, 0.55, 0.56), 0.5), accent, 1.6, 0.12, 0.35)
	part(root, box(L * 0.72, 0.32, W * 0.42), pm, Vector3(0, H * 0.18, 0))
	for sx in [-1.0, 1.0]:
		part(root, box(0.7, H + 0.5, 0.8), hull_mat(base.lerp(Color(0.55, 0.55, 0.56), 0.5), accent, 1.4, 0.35, 0.35), Vector3(sx * (L * 0.5 + 0.45), (H + 0.5) * 0.5, -W * 0.5))
		light(root, Vector3(sx * (L * 0.5 + 0.45), H + 0.6, -W * 0.5), preset.get("beacon_red", Color(1.0, 0.3, 0.25)), 0.4, true)
	part(root, box(L * 0.5, 0.5, 0.55), hull_mat(base, accent, 1.6, 0.3, 0.35), Vector3(0, H * 0.55, W * 0.5 + 0.35))
	# Sunward's broad plates, Meridian's even slats and Ashfall's staggered patches.
	var variant := str(preset.get("variant", "sunward"))
	var panels := 5 if variant == "meridian" else 3
	for i in panels:
		var px := L * (-0.3 + 0.6 * i / panels)
		var offset := W * (0.12 if i % 2 == 0 else -0.12) if variant == "hullbreakers" else 0.0
		part(root, box(L * 0.48 / panels, 0.06, W * 0.8), pm, Vector3(px, H + 0.05, offset))
	# a crane trolley on the top rails with its hoist
	var cx = sys.rng.randf_range(-L * 0.3, L * 0.3)
	part(root, box(0.5, 0.3, W + 0.3), hull_mat(accent.darkened(0.2), base, 2.5, 0.0, 0.3), Vector3(cx, H + 0.2, 0))
	beam(root, Vector3(cx, H, 0), Vector3(cx, H * 0.55, 0), 0.04, gm)
	# floodlights on the top corners onto the work, and amber warning lights
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			spot(root, Vector3(sx * L * 0.45, H, sz * W * 0.5), Vector3(0, H * 0.3, 0), preset.get("spot_color", Color(1.0, 0.93, 0.8)), 2.5, H * 2.5)
	for i in 3: light(root, Vector3(-L * 0.5 + L * i / 2.0, H + 0.15, 0), preset.get("beacon_amber", Color(1.0, 0.6, 0.15)), 0.35, true)
	return root
# welding sparks: small hot flickering points on the work
func sparks(parent: Node3D, center: Vector3, spread: float, n: int) -> void:
	for i in n:
		var p = center + Vector3(sys.rng.randf_range(-1, 1), sys.rng.randf_range(-0.4, 0.4), sys.rng.randf_range(-1, 1)) * spread
		var g = light(parent, p, Color(0.7, 0.85, 1.0), 0.45, true)
		blinkers[blinkers.size() - 1][2] = sys.rng.randf_range(0.25, 0.6)

# ---------------------------------------------------------------- dock frame (a closed lattice box round a docked hull)
func dock_frame(parent: Node3D, L: float, H: float, W: float, base: Color, accent: Color) -> Node3D:
	var root = Node3D.new(); parent.add_child(root)
	var gm = hull_mat(base, accent, 5.0, 0.0, 0.55)
	var xs = [-L * 0.5, L * 0.5]; var ys = [-H * 0.5, H * 0.5]; var zs = [-W * 0.5, W * 0.5]
	for y in ys:
		for z in zs: truss(root, Vector3(xs[0], y, z), Vector3(xs[1], y, z), 0.26, gm)
	for x in xs:
		for y in ys: truss(root, Vector3(x, y, zs[0]), Vector3(x, y, zs[1]), 0.26, gm, 2)
		for z in zs: truss(root, Vector3(x, ys[0], z), Vector3(x, ys[1], z), 0.26, gm, 2)
	# docking clamps reaching in from the frame
	for sx in [-0.25, 0.25]:
		for sz in [-1.0, 1.0]:
			beam(root, Vector3(sx * L, 0, sz * W * 0.5), Vector3(sx * L, 0, sz * W * 0.18), 0.12, gm)
	# work lights onto the hull, a module with lit windows on one side
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			spot(root, Vector3(sx * L * 0.42, sy * H * 0.5, -W * 0.5), Vector3(0, 0, 0), Color(0.75, 1.0, 0.95), 2.2, L * 1.2)
	part(root, box(L * 0.3, H * 0.35, 0.5), hull_mat(base, accent, 2.2, 0.3, 0.3), Vector3(0, H * 0.5 + 0.3, -W * 0.5))
	return root

# ---------------------------------------------------------------- repair drones
func drone(parent: Node3D, col: Color, base: Color) -> Node3D:
	var d = Node3D.new(); parent.add_child(d)
	var hm = hull_mat(base.lightened(0.15), col, 4.0, 0.0, 0.3)
	part(d, box(0.26, 0.1, 0.34), hm)
	for sx in [-1.0, 1.0]:
		part(d, box(0.04, 0.04, 0.22), hm, Vector3(sx * 0.17, 0, 0.12), Vector3(0, sx * 20.0, 0))   # manipulator arms
		part(d, cyl(0.05, 0.06), hm, Vector3(sx * 0.15, 0, -0.16), Vector3(90, 0, 0))   # thrusters
	light(d, Vector3(0, 0.07, 0), col, 0.42, true)
	return d

# ---------------------------------------------------------------- asteroids: real displaced meshes with craters
# An icosphere, subdivided, pushed by layered noise, with crater bowls and raised rims; COLOR.r carries crater depth.
func _icosphere(sub: int) -> Array:
	var t = (1.0 + sqrt(5.0)) / 2.0
	var v = [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0), Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t), Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]
	for i in v.size(): v[i] = v[i].normalized()
	var f = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
	for s in sub:
		var mid = {}; var nf = []
		var m = func(a: int, b: int) -> int:
			var k = str(min(a, b)) + "_" + str(max(a, b))
			if mid.has(k): return mid[k]
			v.append(((v[a] + v[b]) * 0.5).normalized()); mid[k] = v.size() - 1; return v.size() - 1
		for tri in f:
			var a = m.call(tri[0], tri[1]); var b = m.call(tri[1], tri[2]); var c = m.call(tri[2], tri[0])
			nf += [[tri[0], a, c], [tri[1], b, a], [tri[2], c, b], [a, b, c]]
		f = nf
	return [v, f]
# Craggy procedural fallback rock mesh (cleavage planes, ridged strata, crater bowls, creased mineral faces)
# using the same COLOR layout as world/rocks/*.glb (r=cavity AO, g=crater, b=ridge convexity, a=mineral patch).
func _craggy_rock_mesh(subdivisions: int, variant: int) -> ArrayMesh:
	var base = _icosphere(subdivisions)
	var r = RandomNumberGenerator.new(); r.seed = 9100 + variant * 31
	var nz = FastNoiseLite.new(); nz.seed = 77 + variant; nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH; nz.frequency = 1.35
	nz.fractal_type = FastNoiseLite.FRACTAL_RIDGED; nz.fractal_octaves = 4
	var el = Vector3(r.randf_range(0.76, 1.38), r.randf_range(0.54, 0.92), r.randf_range(0.72, 1.18))
	var planes: Array = []
	for i in r.randi_range(5, 8):
		planes.append([Vector3(r.randfn(), r.randfn(), r.randfn()).normalized(), r.randf_range(0.58, 0.84)])
	var craters: Array = []
	for i in r.randi_range(5, 9):
		craters.append([Vector3(r.randfn(), r.randfn(), r.randfn()).normalized(), r.randf_range(0.18, 0.44), r.randf_range(0.05, 0.14)])
	for i in r.randi_range(10, 16):
		craters.append([Vector3(r.randfn(), r.randfn(), r.randfn()).normalized(), r.randf_range(0.05, 0.14), r.randf_range(0.012, 0.035)])
	var vs: Array[Vector3] = []
	var cols: Array[Color] = []
	for p in base[0]:
		var dirv: Vector3 = p
		var rn := nz.get_noise_3dv(dirv * 1.45)
		var rn2 := nz.get_noise_3dv(dirv * 3.8 + Vector3(9, 1, 3))
		var k := 0.88 + rn * 0.26 + rn2 * 0.09
		var ridge_v := clampf((rn + 0.5) * 0.72 + maxf(0.0, rn2) * 0.35, 0.0, 1.0)
		for pl in planes:
			var d: float = dirv.dot(pl[0])
			var lim: float = pl[1]
			if d > lim:
				var cut_k := lim / maxf(d, 0.001)
				if cut_k < k:
					ridge_v = maxf(ridge_v, smoothstep(0.0, 0.12, k - cut_k) * 0.85)
					k = lerpf(k, cut_k, 0.82)
		var dep := 0.0
		for c in craters:
			var ang := acos(clampf(dirv.dot(c[0]), -1.0, 1.0))
			var u := ang / float(c[1])
			if u < 1.35:
				var bowl := (1.0 - u * u) if u < 1.0 else 0.0
				var dr := (u - 1.0) / 0.18
				var rim := exp(-(dr * dr)) * 0.38
				k += (-bowl + rim) * float(c[2])
				dep = maxf(dep, bowl)
				ridge_v = maxf(ridge_v, rim * 1.4)
		k = clampf(k, 0.42, 1.32)
		var cav := clampf((k - 0.45) / 0.65 * (1.0 - dep * 0.55), 0.18, 1.0)
		var patch := clampf(0.5 + rn2 * 0.45, 0.0, 1.0)
		vs.append(dirv * k * el)
		cols.append(Color(cav, dep, clampf(ridge_v, 0.0, 1.0), patch))
	var st = SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in vs.size():
		st.set_color(cols[i]); st.add_vertex(vs[i])
	for tri in base[1]:
		st.add_index(tri[0]); st.add_index(tri[2]); st.add_index(tri[1])
	st.generate_normals()
	return st.commit()

func rock_meshes(landmark: bool = false) -> Array:
	var key := ("%s|%s" % ["hi" if q > 0.5 else "lo", "lm" if landmark else "field"])
	if _rock_cache.has(key): return _rock_cache[key]
	var names: Array = ROCK_NAMES_LANDMARK if landmark else (ROCK_NAMES_HI if q > 0.5 else ROCK_NAMES_LO)
	var fallback_sub := (5 if landmark else 4) if q > 0.5 else (4 if landmark else 3)
	var out: Array = []
	for i in names.size():
		var nm: String = names[i]
		var loaded: Mesh = WR.mesh(nm)
		var ok: bool = loaded != null and not WR.fallbacks.has(nm) and loaded.get_surface_count() > 0 and loaded.surface_get_array_index_len(0) > 0
		if ok and landmark and i == 2 and loaded.surface_get_array_index_len(0) < 20480 * 3:
			ok = false
		out.append(loaded if ok else _craggy_rock_mesh(fallback_sub, i))
	_rock_cache[key] = out
	return out

func rock_mat(kind: int) -> ShaderMaterial:
	return sys.mat("ROCK_HI", {"tint": ROCK_TINTS[kind % 3], "kind": float(kind % 3), "q": q})

func frontier_rock_meshes() -> Array:
	var key := "%s|frontier" % ("hi" if q > 0.5 else "lo")
	if _rock_cache.has(key):
		return _rock_cache[key]
	var fallback_sub := 4 if q > 0.5 else 3
	var out: Array = []
	for i in ROCK_NAMES_FRONTIER.size():
		var nm: String = ROCK_NAMES_FRONTIER[i]
		var loaded: Mesh = WR.mesh(nm)
		var ok: bool = loaded != null and not WR.fallbacks.has(nm) and loaded.get_surface_count() > 0 and loaded.surface_get_array_index_len(0) > 0
		out.append(loaded if ok else _craggy_rock_mesh(fallback_sub, i + 10))
	_rock_cache[key] = out
	return out

func frontier_monolith(parent: Node3D, variant: int, scale_vec: Vector3, kind: int, rot_deg: Vector3) -> MeshInstance3D:
	var meshes := frontier_rock_meshes()
	var m: Mesh = meshes[posmod(variant, meshes.size())]
	var rock := part(parent, m, rock_mat(kind), Vector3.ZERO, rot_deg)
	rock.scale = scale_vec
	return rock

func frontier_cluster(parent: Node3D, spec: Dictionary) -> void:
	var meshes := frontier_rock_meshes()
	var seed_off: int = int(spec.get("seed", 0))
	var spread_x: float = float(spec.get("spread_x", 7.0))
	var spread_z: float = float(spec.get("spread_z", 4.5))
	var spread_y: float = float(spec.get("spread_y", 2.2))
	var yaw: float = float(spec.get("yaw", 0.0))
	var rot_cluster := Basis(Vector3.UP, yaw)
	var boulders: int = int(spec.get("boulders", 2))
	var mediums: int = int(spec.get("mediums", 6))
	var pebbles: int = int(spec.get("pebbles", 14))
	var b_min: float = float(spec.get("boulder_min", 2.1))
	var b_max: float = float(spec.get("boulder_max", 3.8))
	var buckets: Array = []
	for _m in meshes.size():
		buckets.append([])
	var tiers := [
		[boulders, b_min, b_max, 0.55, 0.85],
		[mediums, 0.72, 1.85, 0.90, 1.15],
		[pebbles, 0.18, 0.62, 1.25, 1.45],
	]
	for ti in tiers.size():
		var count_t: int = int(tiers[ti][0])
		var s_lo: float = float(tiers[ti][1])
		var s_hi: float = float(tiers[ti][2])
		var sp_k: float = float(tiers[ti][3])
		var y_k: float = float(tiers[ti][4])
		for i in count_t:
			var ang: float = sys.rng.randf() * TAU
			var rad: float = pow(sys.rng.randf(), 0.68 if ti == 0 else 0.55)
			var local_p := Vector3(
				cos(ang) * rad * spread_x * sp_k + sys.rng.randfn() * spread_x * 0.18,
				sys.rng.randfn() * spread_y * y_k * 0.48,
				sin(ang) * rad * spread_z * sp_k + sys.rng.randfn() * spread_z * 0.18
			)
			var at := rot_cluster * local_p
			var sc: float = lerpf(s_lo, s_hi, pow(sys.rng.randf(), 1.35))
			var aspect := Vector3(
				sys.rng.randf_range(0.64, 1.48),
				sys.rng.randf_range(0.52, 1.18),
				sys.rng.randf_range(0.68, 1.42)
			)
			var rot := Basis.from_euler(Vector3(sys.rng.randf() * TAU, sys.rng.randf() * TAU, sys.rng.randf() * TAU))
			var m_idx: int = posmod(i * 5 + ti * 3 + seed_off + sys.rng.randi_range(0, 3), meshes.size())
			(buckets[m_idx] as Array).append([Transform3D(rot.scaled_local(aspect * sc), at), 0.0])
	for k in meshes.size():
		var items: Array = buckets[k]
		if items.is_empty():
			continue
		var mm: MultiMeshInstance3D = sys.scatter(parent, meshes[k], rock_mat(finish_of(k, seed_off)), items)
		var xforms: Array[Transform3D] = []
		for it in items:
			xforms.append(it[0] as Transform3D)
		mm.set_meta("scatter_xforms", xforms)
		caster(mm)

func frontier_drift(parent: Node3D, anchors: Array, count: int, field_seed: int = 0) -> void:
	if anchors.size() < 2 or count <= 0:
		return
	var meshes := frontier_rock_meshes()
	var buckets: Array = []
	for _m in meshes.size():
		buckets.append([])
	for i in count:
		var seg: int = sys.rng.randi_range(0, anchors.size() - 2)
		var u: float = sys.rng.randf()
		var p0: Vector3 = anchors[seg]
		var p1: Vector3 = anchors[seg + 1]
		var base_p := p0.lerp(p1, u)
		var dir := p1 - p0
		dir.y = 0.0
		var perp := Vector3(-dir.z, 0.0, dir.x).normalized() if dir.length_squared() > 1e-4 else Vector3(0, 0, 1)
		var at: Vector3 = base_p + perp * float(sys.rng.randfn()) * 5.8 + Vector3(float(sys.rng.randfn()) * 3.4, float(sys.rng.randfn()) * 2.4, float(sys.rng.randfn()) * 3.4)
		var sc := lerpf(0.14, 0.54, pow(sys.rng.randf(), 1.9))
		var aspect := Vector3(
			sys.rng.randf_range(0.62, 1.52),
			sys.rng.randf_range(0.48, 1.12),
			sys.rng.randf_range(0.66, 1.46)
		)
		var rot := Basis.from_euler(Vector3(sys.rng.randf() * TAU, sys.rng.randf() * TAU, sys.rng.randf() * TAU))
		var m_idx: int = posmod(i * 7 + field_seed, meshes.size())
		(buckets[m_idx] as Array).append([Transform3D(rot.scaled_local(aspect * sc), at), 0.0])
	for k in meshes.size():
		var items: Array = buckets[k]
		if items.is_empty():
			continue
		var mm: MultiMeshInstance3D = sys.scatter(parent, meshes[k], rock_mat(finish_of(k, field_seed + 1)), items)
		var xforms: Array[Transform3D] = []
		for it in items:
			xforms.append(it[0] as Transform3D)
		mm.set_meta("scatter_xforms", xforms)
		caster(mm)

# ---------------------------------------------------------------- Jump Gate 3D landmark (Issue 3633, RULEBOOK 6.9a)
# Custom faceted ArrayMesh via SurfaceTool (zero PrimitiveMesh, zero procedural noise volumetric shaders):
# multi-part ancient Starwright/Meridian monolithic jump gate with outer segmented dark-titanium armor ring
# and chamfered ribs, 4 wide-stanced structural pylon stanchions with beveled feet, and inner copper/amber-gold
# waveguide collar with resonator teeth framing an open hollow starfield portal.

func _emit_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, outward: Vector3, col: Color) -> void:
	var n := (c - a).cross(b - a)
	if n.length_squared() < 1e-10:
		return
	if n.dot(outward) < 0.0:
		var tmp := b
		b = c
		c = tmp
		n = -n
	n = n.normalized()
	st.set_color(col)
	st.set_normal(n)
	st.add_vertex(a)
	st.set_color(col)
	st.set_normal(n)
	st.add_vertex(b)
	st.set_color(col)
	st.set_normal(n)
	st.add_vertex(c)

func _emit_quad(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, outward: Vector3, col: Color) -> void:
	_emit_tri(st, p0, p1, p2, outward, col)
	_emit_tri(st, p0, p2, p3, outward, col)

func _emit_ring_arc(st: SurfaceTool, profile: Array, r_mid: float, a0: float, a1: float, steps: int, cap_ends: bool, cap_col: Color) -> void:
	var n_pts := profile.size()
	for s in steps:
		var ang0 := lerpf(a0, a1, float(s) / float(steps))
		var ang1 := lerpf(a0, a1, float(s + 1) / float(steps))
		var am := (ang0 + ang1) * 0.5
		var c0 := cos(ang0)
		var s0 := sin(ang0)
		var c1 := cos(ang1)
		var s1 := sin(ang1)
		var cm := cos(am)
		var sm := sin(am)
		for j in n_pts:
			var jn := (j + 1) % n_pts
			var pr0: Array = profile[j]
			var pr1: Array = profile[jn]
			var r0: float = float(pr0[0])
			var z0: float = float(pr0[1])
			var r1: float = float(pr1[0])
			var z1: float = float(pr1[1])
			var col: Color = pr0[2]
			var v0 := Vector3(c0 * r0, s0 * r0, z0)
			var v1 := Vector3(c0 * r1, s0 * r1, z1)
			var v2 := Vector3(c1 * r1, s1 * r1, z1)
			var v3 := Vector3(c1 * r0, s1 * r0, z0)
			var out_2d := Vector2(z1 - z0, -(r1 - r0))
			var mid_2d := Vector2((r0 + r1) * 0.5 - r_mid, (z0 + z1) * 0.5)
			if out_2d.dot(mid_2d) < 0.0:
				out_2d = -out_2d
			var out_3d := Vector3(cm * out_2d.x, sm * out_2d.x, out_2d.y)
			_emit_quad(st, v0, v1, v2, v3, out_3d, col)
	if cap_ends:
		for end_i in 2:
			var ang := a0 if end_i == 0 else a1
			var ca := cos(ang)
			var sa := sin(ang)
			var ctr := Vector3(ca * r_mid, sa * r_mid, 0.0)
			var out_cap := Vector3(sa, -ca, 0.0) if end_i == 0 else Vector3(-sa, ca, 0.0)
			for j in n_pts:
				var jn := (j + 1) % n_pts
				var pr0: Array = profile[j]
				var pr1: Array = profile[jn]
				var p0 := Vector3(ca * float(pr0[0]), sa * float(pr0[0]), float(pr0[1]))
				var p1 := Vector3(ca * float(pr1[0]), sa * float(pr1[0]), float(pr1[1]))
				_emit_tri(st, ctr, p0, p1, out_cap, cap_col)

func _oct_section(ht: float, hz: float, bev: float) -> Array:
	var b := minf(bev, minf(ht, hz) * 0.45)
	return [
		Vector2(ht, hz - b),
		Vector2(ht - b, hz),
		Vector2(-ht + b, hz),
		Vector2(-ht, hz - b),
		Vector2(-ht, -hz + b),
		Vector2(-ht + b, -hz),
		Vector2(ht - b, -hz),
		Vector2(ht, -hz + b),
	]

func _emit_chamfered_prism(st: SurfaceTool, angle: float, r0: float, ht0: float, hz0: float, bev0: float, z_off0: float,
		r1: float, ht1: float, hz1: float, bev1: float, z_off1: float, col_main: Color, col_bevel: Color, col_tip: Color) -> void:
	var u_r := Vector3(cos(angle), sin(angle), 0.0)
	var u_t := Vector3(-sin(angle), cos(angle), 0.0)
	var u_z := Vector3(0.0, 0.0, 1.0)
	var s0 := _oct_section(ht0, hz0, bev0)
	var s1 := _oct_section(ht1, hz1, bev1)
	var c0 := u_r * r0 + u_z * z_off0
	var c1 := u_r * r1 + u_z * z_off1
	var mid := (c0 + c1) * 0.5
	var ring0: Array[Vector3] = []
	var ring1: Array[Vector3] = []
	for i in 8:
		var q0: Vector2 = s0[i]
		var q1: Vector2 = s1[i]
		ring0.append(c0 + u_t * q0.x + u_z * q0.y)
		ring1.append(c1 + u_t * q1.x + u_z * q1.y)
	for i in 8:
		var inx := (i + 1) % 8
		var is_bevel := (i % 2) == 0
		var face_col := col_bevel if is_bevel else col_main
		var fc := (ring0[i] + ring0[inx] + ring1[inx] + ring1[i]) * 0.25
		_emit_quad(st, ring0[i], ring0[inx], ring1[inx], ring1[i], fc - mid, face_col)
	for i in 8:
		var inx := (i + 1) % 8
		_emit_tri(st, c0, ring0[i], ring0[inx], -u_r, col_main.darkened(0.20))
		_emit_tri(st, c1, ring1[i], ring1[inx], u_r, col_tip)

func _jump_gate_outer_ring_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c_armor := Color(0.84, 0.88, 0.94)
	var c_bevel := Color(1.0, 0.96, 0.90)
	var c_throat := Color(0.46, 0.50, 0.56)
	var c_groove := Color(0.36, 0.40, 0.46)
	var c_rib := Color(0.92, 0.90, 0.86)
	var c_rib_side := Color(0.60, 0.63, 0.68)
	var core_prof := [
		[3.82, -0.34, c_groove], [3.82, 0.34, c_groove], [3.70, 0.44, c_throat], [3.14, 0.44, c_throat],
		[3.04, 0.34, c_groove], [3.04, -0.34, c_groove], [3.14, -0.44, c_throat], [3.70, -0.44, c_throat],
	]
	_emit_ring_arc(st, core_prof, 3.43, 0.0, TAU, 16, false, c_groove)
	var armor_prof := [
		[3.98, -0.40, c_armor], [3.98, 0.40, c_bevel], [3.82, 0.56, c_armor], [3.22, 0.56, c_bevel],
		[3.08, 0.42, c_throat], [3.08, -0.42, c_bevel], [3.22, -0.56, c_armor], [3.82, -0.56, c_bevel],
	]
	var segs := 16
	var gap_rad := 0.045
	for i in segs:
		var a0 := TAU * float(i) / float(segs) + gap_rad
		var a1 := TAU * float(i + 1) / float(segs) - gap_rad
		_emit_ring_arc(st, armor_prof, 3.53, a0, a1, 1, true, c_throat)
	var rib_prof := [
		[4.24, -0.46, c_rib], [4.24, 0.46, c_bevel], [4.04, 0.66, c_rib], [3.12, 0.66, c_bevel],
		[2.98, 0.52, c_rib_side], [2.98, -0.52, c_bevel], [3.12, -0.66, c_rib], [4.04, -0.66, c_bevel],
	]
	var rib_half := 0.068
	for i in 8:
		var ra := TAU * float(i) / 8.0 + TAU / 16.0
		_emit_ring_arc(st, rib_prof, 3.61, ra - rib_half, ra + rib_half, 1, true, c_rib_side)
	return st.commit()

func _jump_gate_pylons_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c_steel := Color(0.74, 0.78, 0.84)
	var c_bevel := Color(0.98, 0.96, 0.92)
	var c_tip := Color(0.92, 0.86, 0.76)
	var c_clamp := Color(1.0, 0.78, 0.48)
	for deg in [32.0, 148.0, 212.0, 328.0]:
		var ang := deg_to_rad(deg)
		# Heavy beveled clamp saddle wrapping the outer armor ring.
		_emit_chamfered_prism(st, ang, 3.52, 0.50, 0.78, 0.16, 0.0, 4.54, 0.44, 0.72, 0.14, 0.04, c_steel, c_bevel, c_tip)
		# Tapered monolithic stabilizer fin reaching radially outward with forward guide rake.
		_emit_chamfered_prism(st, ang, 4.46, 0.34, 0.58, 0.11, 0.04, 5.42, 0.15, 0.24, 0.05, 0.24, c_steel.lightened(0.08), c_bevel, c_tip)
		# Inner waveguide anchor bracket locking onto the copper collar.
		_emit_chamfered_prism(st, ang, 2.66, 0.22, 0.38, 0.07, 0.0, 3.22, 0.28, 0.46, 0.08, 0.0, c_steel, c_clamp, c_clamp)
	return st.commit()

func _jump_gate_waveguide_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c_copper := Color(0.92, 0.72, 0.46)
	var c_gold := Color(1.0, 0.88, 0.64)
	var c_inner := Color(1.0, 0.94, 0.78)
	var wg_prof := [
		[3.04, -0.22, c_copper], [3.04, 0.22, c_gold], [2.92, 0.32, c_copper], [2.76, 0.32, c_gold],
		[2.64, 0.20, c_inner], [2.64, -0.20, c_gold], [2.76, -0.32, c_copper], [2.92, -0.32, c_gold],
	]
	_emit_ring_arc(st, wg_prof, 2.84, 0.0, TAU, 24, false, c_copper)
	for i in 8:
		var ang := TAU * float(i) / 8.0
		_emit_chamfered_prism(st, ang, 2.38, 0.14, 0.18, 0.04, 0.0, 2.74, 0.22, 0.26, 0.05, 0.0, c_copper, c_gold, c_inner)
	return st.commit()

func jump_gate(parent: Node3D) -> Dictionary:
	var root := Node3D.new()
	root.name = "JumpGate"
	parent.add_child(root)

	var mat_armor: StandardMaterial3D = sys.std(Color(0.24, 0.27, 0.32), 0.0, 0.84, 0.32)
	mat_armor.vertex_color_use_as_albedo = true
	mat_armor.rim_enabled = true
	mat_armor.rim = 0.45
	mat_armor.rim_tint = 0.55

	var mat_pylon: StandardMaterial3D = sys.std(Color(0.18, 0.20, 0.25), 0.0, 0.88, 0.36)
	mat_pylon.vertex_color_use_as_albedo = true
	mat_pylon.rim_enabled = true
	mat_pylon.rim = 0.50
	mat_pylon.rim_tint = 0.60

	var mat_waveguide: StandardMaterial3D = sys.std(Color(0.84, 0.56, 0.24), 0.0, 0.90, 0.24)
	mat_waveguide.vertex_color_use_as_albedo = true
	mat_waveguide.emission_enabled = true
	mat_waveguide.emission = Color(1.0, 0.64, 0.24)
	mat_waveguide.emission_energy_multiplier = 0.90
	mat_waveguide.rim_enabled = true
	mat_waveguide.rim = 0.40
	mat_waveguide.rim_tint = 0.35

	var outer_mi := part(root, _jump_gate_outer_ring_mesh(), mat_armor)
	outer_mi.name = "OuterRing"
	var pylons_mi := part(root, _jump_gate_pylons_mesh(), mat_pylon)
	pylons_mi.name = "Pylons"

	var inner_pivot := Node3D.new()
	inner_pivot.name = "WaveguidePivot"
	root.add_child(inner_pivot)
	var waveguide_mi := part(inner_pivot, _jump_gate_waveguide_mesh(), mat_waveguide)
	waveguide_mi.name = "WaveguideCollar"

	var rim_light := OmniLight3D.new()
	rim_light.name = "GateKeyLight"
	rim_light.light_color = Color(1.0, 0.72, 0.38)
	rim_light.light_energy = 1.8
	rim_light.omni_range = 12.0
	rim_light.omni_attenuation = 0.9
	rim_light.position = Vector3(0.0, 0.0, 3.2)
	rim_light.shadow_enabled = false
	rim_light.light_cull_mask = 1
	root.add_child(rim_light)

	return {
		"root": root,
		"inner": inner_pivot,
		"outer": outer_mi,
		"pylons": pylons_mi,
		"waveguide": waveguide_mi,
	}

# Region scenery reuses the same plated parts and authored craggy rock meshes as stops.
# Issue 2029: the three rock finishes (rock_mat 0 to 2) are spread over the meshes by a stable rule, finish_of(k, field_seed),
# so each field shows all three and no two neighbouring fields line up; it draws nothing from sys.rng, so positions are as before.
static func finish_of(mesh_index: int, field_seed: int) -> int:
	return posmod(mesh_index + field_seed, 3)
func region_rocks(parent: Node3D, count: int, spread: float, field_seed: int = 0) -> void:
	var meshes = rock_meshes()
	for k in meshes.size():
		var items: Array = []
		var per_mesh := maxi(1, count / meshes.size())
		for i in per_mesh:
			var at = Vector3(sys.rng.randfn() * spread * 1.15, sys.rng.randfn() * 1.05, sys.rng.randfn() * spread * 1.15)
			var u: float = sys.rng.randf()
			var sc := lerpf(0.24, 1.55, pow(u, 1.85))
			var aspect := Vector3(sys.rng.randf_range(0.78, 1.26), sys.rng.randf_range(0.62, 1.06), sys.rng.randf_range(0.78, 1.24))
			var rot := Basis.from_euler(Vector3(sys.rng.randf() * TAU, sys.rng.randf() * TAU, sys.rng.randf() * TAU))
			items.append([Transform3D(rot.scaled(aspect * sc), at), 0.0])
		var mm: MultiMeshInstance3D = sys.scatter(parent, meshes[k], rock_mat(finish_of(k, field_seed)), items)
		caster(mm)

func mining_rig(parent: Node3D, scale_value: float) -> Node3D:
	var rig = Node3D.new(); parent.add_child(rig); rig.scale = Vector3.ONE * scale_value
	var material = hull_mat(Color(0.29, 0.28, 0.26), Color(0.35, 0.32, 0.25), 4, 0)
	truss(rig, Vector3(-2.4, 0, 0), Vector3(2.4, 0, 0), 0.45, material, 5)
	for x in [-2.0, 2.0]:
		part(rig, box(1.1, 0.65, 1.2), material, Vector3(x, 0.4, 0))
		beam(rig, Vector3(x, 0, 0), Vector3(x * 0.65, -1.2, 0.8), 0.16, material)
		light(rig, Vector3(x, 0.85, 0), Color(0.7, 0.55, 0.3), 0.42)
	return rig

func hollow_asteroid(parent: Node3D) -> void:
	# An open excavation shaft cut through a scanned craggy asteroid, ringed by blasted boulders and a mining gantry.
	var shader := ShaderKeep.of(preload("res://ui/campaign/map3d_shaders.gd").hollow_rock())
	var material = ShaderMaterial.new(); material.shader = shader
	material.set_shader_parameter("tint", Color(0.22, 0.20, 0.18))
	material.set_shader_parameter("kind", 0.0)
	material.set_shader_parameter("q", q)
	var rock = part(parent, rock_meshes(true)[2], material); rock.scale = Vector3(14.5, 11.5, 13.5)
	var collar_meshes = rock_meshes(false)
	var rim_count := 16 if q > 0.5 else 8
	var buckets: Array = [[], [], []]
	for i in rim_count:
		var ang: float = TAU * float(i) / float(rim_count) + float(sys.rng.randf_range(-0.14, 0.14))
		var rr: float = sys.rng.randf_range(3.9, 5.1)
		var pos := Vector3(cos(ang) * rr, float(sys.rng.randf_range(4.4, 5.5)), sin(ang) * rr)
		var sc: float = sys.rng.randf_range(0.95, 1.75)
		var rot := Basis.from_euler(Vector3(sys.rng.randf() * TAU, sys.rng.randf() * TAU, sys.rng.randf() * TAU))
		var aspect := Vector3(sys.rng.randf_range(0.8, 1.35), sys.rng.randf_range(0.55, 0.95), sys.rng.randf_range(0.8, 1.3))
		buckets[i % 3].append([Transform3D(rot.scaled_local(aspect * sc), pos), 0.0])
	for b in 3:
		if not (buckets[b] as Array).is_empty():
			var collar_mm: MultiMeshInstance3D = sys.scatter(parent, collar_meshes[b % collar_meshes.size()], rock_mat(b % 2), buckets[b])
			var c_xforms: Array[Transform3D] = []
			for it in (buckets[b] as Array):
				c_xforms.append(it[0] as Transform3D)
			collar_mm.set_meta("scatter_xforms", c_xforms)
			caster(collar_mm)
	var rig = mining_rig(parent, 1.8); rig.position = Vector3(2.8, 6.3, 0.8); rig.rotation.z = -0.18
	truss(parent, Vector3(-4, 6.3, 0), Vector3(5, 6.3, 0), 0.65, hull_mat(Color(0.25, 0.25, 0.26), Color(0.4, 0.35, 0.27), 4, 0))

func storm_core(parent: Node3D) -> void:
	var bolt = sys.std(Color(0.22, 0.35, 0.65), 0.3, 0, 1)
	var points = [Vector3(-4, 2, 0), Vector3(-1.5, 2.2, -1), Vector3(-2.2, 2.3, 1), Vector3(1.2, 2.2, 0), Vector3(3, 2, 2)]
	for i in points.size() - 1: beam(parent, points[i], points[i + 1], 0.08, bolt)
# an asteroid field along the sun orbit through a stop, a few big rocks at the stop itself
func belt(parent: Node3D, theta: float, r: float, node_pos: Vector3, kind: int) -> void:
	var meshes = rock_meshes(); var m = rock_mat(kind)
	var n = 90 if q > 0.5 else 30
	for k in meshes.size():
		var items = []
		for i in n / meshes.size():
			var a = theta + sys.rng.randfn() * (3.0 / r); var rr = r + sys.rng.randfn() * 0.9   # the field stays within its own stop
			var p = Vector3(cos(a) * rr, sys.rng.randfn() * 0.45 + 0.7, -sin(a) * rr) - node_pos
			var s = pow(sys.rng.randf(), 2.2) * 0.38 + 0.06
			items.append([Transform3D(sys.rand_basis(s), p), 0.0])
		if k < 3:   # the big ones at the stop
			items.append([Transform3D(sys.rand_basis(sys.rng.randf_range(0.7, 1.15)), Vector3(sys.rng.randf_range(-1.8, 1.8), sys.rng.randf_range(0.8, 2.0), sys.rng.randf_range(-1.4, 1.4))), 0.0])
		var mm = sys.scatter(parent, meshes[k], m, items)
		caster(mm)
