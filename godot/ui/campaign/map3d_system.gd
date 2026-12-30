extends RefCounted
# The star system behind the 3D sector map (G3, R51): the Hollow Sun at the centre (a dead black star ringed in slow fire),
# the sky and its parallax layers, and the place each stop sits in
# (planets with atmospheres and moons, stations, asteroid fields, nebula pockets, wreck fields). Presentation only:
# its randomness is the map's own generator, never the rules' PRNG.
#
# Faction looks follow the approved lore (lore_bible_r8.md, R59): colours and visuals only. Faction ids are the game ids
# (R590); FLOOK maps them to the stems faction_looks.json keeps.

const SH := preload("res://ui/campaign/map3d_shaders.gd")
const ShaderKeep := preload("res://render/shader_keep.gd")
const HS := preload("res://world/sky/hollow_sun_shader.gd")
const World := preload("res://world/world.gd")
const WR := preload("res://world/world_rocks.gd")
const LIVING := preload("res://world/world_living.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const OrdersKit := preload("res://ui/theme/orders_kit.gd")

# One presentation table, indexed by RUN.sector. Distances, light and atmosphere never enter the run or its PRNG.
const APPROACH := [
	{"sun_scale": 0.6, "sun_pos": Vector3(76, 1, -39), "disc_outer": 2.5, "disc_gain": 0.28, "lens_gain": 0.4, "star_exposure": 0.1,
		"sun_energy": 0.8, "sun_color": Color(0.65, 0.76, 1.0), "planet_floor": 0.28, "ambient": 0.42, "fill": 0.42, "local_fill": 1.0, "nebula": 0.5, "saturation": 0.5,
		"stars": 1.0, "star_void": 0.0, "heat": 0.0, "debris": 0.3, "ember": 0.16,
		"ring_inner": 3.2, "ring_outer": 4.2, "infall": 0.0, "extent": 110.0, "start": Vector3(-48, 0, 26), "run": 96.0, "slope": -50.0, "curve": 0.0, "lane_width": 64.0, "bend": 0.0,
		"fit_sun": true, "arrival_zoom": 0.88, "arrival_lean": 0.16, "arrival_seconds": 1.2},
	{"sun_scale": 1.3, "sun_pos": Vector3(18, 1, -6), "disc_outer": 3.0, "disc_gain": 0.55, "lens_gain": 0.7, "star_exposure": 0.2,
		"sun_energy": 5.0, "sun_color": Color(1.0, 0.7, 0.48), "planet_floor": 0.08, "ambient": 0.28, "fill": 0.22, "local_fill": 0.45, "nebula": 0.28, "saturation": 0.65,
		"stars": 0.7, "star_void": 0.65, "heat": 0.08, "debris": 1.0, "ember": 0.3,
		"ring_inner": 3.3, "ring_outer": 5.2, "infall": 0.0, "extent": 135.0, "start": Vector3(-112, 0, 26), "run": 96.0, "slope": -128.0, "curve": 84.0, "lane_width": 80.0, "bend": 0.08,
		"fit_sun": true, "arrival_zoom": 0.88, "arrival_lean": 0.16, "arrival_seconds": 1.2},
	{"sun_scale": 2.2, "sun_pos": Vector3(88, 1, -5), "disc_outer": 3.2, "disc_gain": 1.1, "lens_gain": 1.15, "star_exposure": 1.0,
		"sun_energy": 11.0, "sun_color": Color(1.0, 0.62, 0.34), "planet_floor": 0.015, "ambient": 0.1, "fill": 0.06, "local_fill": 0.12, "nebula": 0.065, "saturation": 0.3,
		"stars": 0.28, "star_void": 0.95, "heat": 0.8, "debris": 0.65, "ember": 0.5,
		"ring_inner": 3.3, "ring_outer": 4.8, "infall": 1.0, "extent": 115.0, "start": Vector3(-48, 0, 24), "run": 96.0, "slope": -180.0, "curve": 152.0, "lane_width": 84.0, "bend": -0.16,
		"fit_sun": true, "arrival_zoom": 0.88, "arrival_lean": 0.16, "arrival_seconds": 1.2},
]
var approach: Dictionary = APPROACH[0]
var sector_no := 1
const REGION_SCENERY := {"boneyard": "fleet_graveyard", "nebula": "storm_core", "world": "contested_planet", "frontier": "hollow_asteroid", "deep": "far_derelicts"}
var region := ""

# A stop owns its formation seed. Danger only selects the lead class and escort count;
# rebuilding or visiting another stop cannot change its heading, height or spacing.
static func fight_group(n: Dictionary, sector: int, danger: int) -> Array:
	var random := RandomNumberGenerator.new()
	random.seed = hash(str(sector) + "|" + str(n["id"]) + "|group")
	var kind = str(n["type"])
	var lead = "Frigate" if danger == 1 else ("Destroyer" if danger == 2 else "Cruiser")
	var length = 4.4 if danger == 1 else (4.8 if danger == 2 else 5.4)
	var escort_roll = random.randi_range(0, 1)
	var escorts = escort_roll if danger == 1 else 2
	if kind == "elite": lead = "Cruiser"; length = 5.6; escorts = 2
	if kind == "boss": lead = "capital"; length = 9.0; escorts = 0
	var group := [{"cls": lead, "length": length, "at": Vector3(0.35, 1.8, 0), "yaw": random.randf_range(-0.07, 0.07)}]
	# Keep a lone wingmate inside the nine-unit stop footprint at every heading.
	var trail := 1.8 if escorts == 1 else 2.0
	for i in escorts:
		group.append({"cls": "Frigate", "length": random.randf_range(1.8, 2.3),
			"at": Vector3(-trail - i * 0.55 + random.randf_range(-0.25, 0.2), random.randf_range(1.25, 1.65), (-1.0 if i == 0 else 1.0) * random.randf_range(1.6, 2.0)),
			"yaw": random.randf_range(-0.18, 0.18)})
	return group

static func sector_look(sector: int) -> Dictionary:
	return APPROACH[clampi(sector - 1, 0, APPROACH.size() - 1)]

# Constant lane width avoids squeezing the last forks into the disc. Only presentation coordinates change.
static func stop_position(n: Dictionary, columns: int, sector: int) -> Vector3:
	var a = sector_look(sector)
	var t = float(n["col"]) / float(maxi(2, columns) - 1)
	return a["start"] + Vector3(float(a["run"]) * t, 0,
		float(a["slope"]) * t + float(a["curve"]) * t * t + (float(n["y"]) - 0.5) * float(a["lane_width"]))

func set_sector(sector: int) -> void:
	sector_no = clampi(sector, 1, APPROACH.size())
	approach = sector_look(sector)
	sun_pos = approach["sun_pos"]

# Reuse the world's baked nebula, with a map-only shader variant. Battle skies are unchanged.
func approach_sky(env: Environment) -> void:
	var m: ShaderMaterial = env.sky.sky_material
	m.shader = ShaderKeep.of(SH.map_sky())
	m.set_shader_parameter("neb_gain", 0.0 if region == "deep" else approach["nebula"])
	m.set_shader_parameter("map_saturation", approach["saturation"])
	m.set_shader_parameter("map_heat", approach["heat"])
	m.set_shader_parameter("map_star_void", approach["star_void"])
	m.set_shader_parameter("star_k", float(m.get_shader_parameter("star_k")) * float(approach["stars"]) * (0.67 if region == "deep" else 1.0))
	m.set_shader_parameter("sun_k", 0.0)
	m.set_shader_parameter("lamp", PackedVector4Array([Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]))

func sky_direction(cam: Camera3D, env: Environment) -> void:
	if not is_instance_valid(cam) or env == null or env.sky == null or not (env.sky.sky_material is ShaderMaterial):
		return
	var mat := env.sky.sky_material as ShaderMaterial
	var dir := (sun_pos - cam.global_position).normalized()
	var prev: Variant = mat.get_shader_parameter("map_sun_dir")
	if prev is Vector3 and (prev as Vector3).is_equal_approx(dir):
		return
	mat.set_shader_parameter("map_sun_dir", dir)

# Map halo animation only: 0 plain, 1 synchronized pulse, 2 rainbow edges, 3 corona.
const HALO_STYLE := {"meridian": 1, "glasswrights": 2, "eclipse": 3}
# planet palettes: [kind, a, b, atmosphere]
const PLANETS := [
	[0, Color(0.55, 0.42, 0.3), Color(0.24, 0.16, 0.11), Color(1.0, 0.62, 0.38)],
	[1, Color(0.36, 0.42, 0.26), Color(0.06, 0.16, 0.32), Color(0.45, 0.7, 1.0)],
	[2, Color(0.78, 0.62, 0.44), Color(0.42, 0.26, 0.18), Color(1.0, 0.75, 0.5)],
	[2, Color(0.52, 0.6, 0.72), Color(0.2, 0.26, 0.4), Color(0.55, 0.75, 1.0)],
	[3, Color(0.8, 0.86, 0.92), Color(0.42, 0.52, 0.62), Color(0.65, 0.85, 1.0)],
	[4, Color(0.2, 0.15, 0.13), Color(0.06, 0.04, 0.04), Color(1.0, 0.45, 0.2)],
	[0, Color(0.5, 0.36, 0.44), Color(0.2, 0.12, 0.18), Color(0.85, 0.55, 1.0)],
]

var q := 1.0                 # 1 high quality, 0 low
var backdrop_k := 1.0        # the backdrop's strength (near stars, embers in the debris ring); map3d sets 0.5 for the Briefing build
var rng: RandomNumberGenerator
var sun_pos := Vector3(0, 1.0, 0)
var _rock_meshes: Array = []
var sector_world: Node3D

static func look(fac) -> Dictionary:
	var id := str(fac).to_lower()
	var finish := FLOOK.hull_finish(id if FLOOK.has(id) else FLOOK.FALLBACK)
	var accent := text_col(id)
	return {"base": Color.html(finish["base"]), "main": Color.html(finish["trim"]),
		"light": accent, "text": accent, "look": HALO_STYLE.get(id, 0)}

static func text_col(fac) -> Color:
	return OrdersKit.faction_accent(str(fac))

const CODES := {
	"SKY": SH.SKY, "INFALL": SH.INFALL, "STARPTS": SH.STARPTS, "NEB_SHEET": SH.NEB_SHEET, "GLOW": SH.GLOW,
	"PLANET": SH.PLANET, "ATMO": SH.ATMO, "ROCK": SH.ROCK, "ORBIT": SH.ORBIT, "LANE": SH.LANE,
	"LANE_FLAT": SH.LANE_FLAT, "RING": SH.RING, "CLOUD": SH.CLOUD, "HULL": SH.HULL, "SOLAR": SH.SOLAR,
	"RADIATOR": SH.RADIATOR, "ROCK_HI": SH.ROCK_HI, "CLOUDS": SH.CLOUDS, "HALO": SH.HALO, "TERR": SH.TERR,
	"BH_DISC": SH.BH_DISC, "BH_FRONT": SH.BH_FRONT, "BH_LENS": SH.BH_LENS, "BH_SHADOW": SH.BH_SHADOW,
	"BH_LENSED": SH.BH_LENSED, "THREAT": SH.THREAT,
}

func _sh(name: Variant) -> Shader:
	if name is Shader: return name  # Dead hulls already have a kept shader for their cut.
	return ShaderKeep.of(SH.briefing_world() if name == "BRIEFING_WORLD" else CODES[name])
func mat(name: Variant, params: Dictionary = {}) -> ShaderMaterial:
	var m = ShaderMaterial.new(); m.shader = _sh(name)
	for k in params: m.set_shader_parameter(k, params[k])
	m.set_meta("map_mat", true)   # one of the map's own shaders: map3d dims a stop's by "gain", "light" or "ember"
	return m
func mi(mesh: Mesh, m: Material, at: Vector3 = Vector3.ZERO, sc: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var n = MeshInstance3D.new(); n.mesh = mesh; n.material_override = m; n.position = at; n.scale = sc
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; return n
func sphere(r: float, seg: int = 48, rings: int = 24) -> SphereMesh:
	var s = SphereMesh.new(); s.radius = r; s.height = r * 2.0; s.radial_segments = seg; s.rings = rings; return s
func quad(w: float, h: float) -> QuadMesh:
	var m = QuadMesh.new(); m.size = Vector2(w, h); return m
func flat(w: float, d: float) -> PlaneMesh:
	var p = PlaneMesh.new(); p.size = Vector2(w, d); return p
func std(col: Color, emit: float = 0.0, metal: float = 0.4, rough: float = 0.5) -> StandardMaterial3D:
	var m = StandardMaterial3D.new(); m.albedo_color = col; m.metallic = metal; m.roughness = rough
	if emit > 0.0: m.emission_enabled = true; m.emission = col; m.emission_energy_multiplier = emit
	return m

# A strip along a circle arc in the chart plane (UV.x across the strip, UV.y along it).
func arc_mesh(r: float, w: float, a0: float, a1: float, seg: int) -> ArrayMesh:
	var st = SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in seg:
		var t0 = float(i) / seg; var t1 = float(i + 1) / seg
		var b0 = lerp(a0, a1, t0); var b1 = lerp(a0, a1, t1)
		var p = [Vector3(cos(b0) * (r - w * 0.5), 0, -sin(b0) * (r - w * 0.5)), Vector3(cos(b0) * (r + w * 0.5), 0, -sin(b0) * (r + w * 0.5)),
			Vector3(cos(b1) * (r - w * 0.5), 0, -sin(b1) * (r - w * 0.5)), Vector3(cos(b1) * (r + w * 0.5), 0, -sin(b1) * (r + w * 0.5))]
		var uv = [Vector2(0, t0), Vector2(1, t0), Vector2(0, t1), Vector2(1, t1)]
		for k in [0, 1, 2, 1, 3, 2]:
			st.set_uv(uv[k]); st.set_normal(Vector3.UP); st.add_vertex(p[k])
	return st.commit()
# A straight ribbon in the chart plane from a to b (UV.x across, UV.y from a to b).
func ribbon(a: Vector3, b: Vector3, w: float) -> ArrayMesh:
	var d = (b - a); d.y = 0.0; var side = Vector3(-d.z, 0, d.x).normalized() * w * 0.5
	var st = SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var p = [a - side, a + side, b - side, b + side]; var uv = [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1)]
	for k in [0, 1, 2, 1, 3, 2]:
		st.set_uv(uv[k]); st.set_normal(Vector3.UP); st.add_vertex(p[k])
	return st.commit()
# The lane and the fleet share this curve. Bend outward with the orbital flow,
# including radial hops, rather than cutting straight across the system.
static func route_curve(a: Vector3, b: Vector3, centre := Vector3.ZERO, bend := 0.16) -> Curve3D:
	var curve := Curve3D.new()
	curve.bake_interval = 0.12
	var middle := (a + b) * 0.5
	var outward := Vector3(middle.x - centre.x, 0, middle.z - centre.z).normalized()
	var control := middle + outward * clampf(a.distance_to(b) * bend, -6.0, 6.0)
	curve.add_point(a, Vector3.ZERO, (control - a) * (2.0 / 3.0))
	curve.add_point(b, (control - b) * (2.0 / 3.0), Vector3.ZERO)
	return curve

func lane_curve(a: Vector3, b: Vector3) -> Curve3D:
	return route_curve(a, b, sun_pos, float(approach["bend"]))

func route_ribbon(curve: Curve3D, w: float, trim_a: float, trim_b: float) -> ArrayMesh:
	var length := curve.get_baked_length()
	var start := minf(trim_a, length * 0.4)
	var end := maxf(length - trim_b, length * 0.6)
	var segments := 48 if q > 0.5 else 24
	var st := SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in segments:
		var vertices: Array = []
		var uvs: Array = []
		for j in 2:
			var t := float(i + j) / segments
			var distance := lerpf(start, end, t)
			var p := curve.sample_baked(distance)
			var tangent := curve.sample_baked(minf(length, distance + 0.1)) - curve.sample_baked(maxf(0.0, distance - 0.1))
			var side := Vector3(-tangent.z, 0, tangent.x).normalized() * w * 0.5
			vertices.append_array([p - side, p + side])
			uvs.append_array([Vector2(0, t), Vector2(1, t)])
		for k in [0, 1, 2, 1, 3, 2]:
			st.set_uv(uvs[k]); st.set_normal(Vector3.UP); st.add_vertex(vertices[k])
	return st.commit()
# A small craggy faceted fallback rock (cleavage planes + ridged faces) when authored rock GLBs are unavailable.
func rock_mesh(seed_v: int) -> ArrayMesh:
	var r2 = RandomNumberGenerator.new(); r2.seed = seed_v
	var arr = SphereMesh.new(); arr.radius = 1.0; arr.height = 2.0; arr.radial_segments = 11; arr.rings = 7
	var a = arr.get_mesh_arrays(); var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]; var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	var el = Vector3(r2.randf_range(0.75, 1.38), r2.randf_range(0.52, 0.88), r2.randf_range(0.70, 1.22))
	var planes: Array = []
	for i in 7:
		planes.append([Vector3(r2.randfn(), r2.randfn(), r2.randfn()).normalized(), r2.randf_range(0.58, 0.86)])
	var ridges: Array = []
	for i in 5:
		ridges.append([Vector3(r2.randfn(), r2.randfn(), r2.randfn()).normalized(), r2.randf_range(0.12, 0.26)])
	var cache := {}
	for i in v.size():
		var key = (v[i] * 1000.0).round()
		if not cache.has(key):
			var dir: Vector3 = v[i].normalized() if v[i].length() > 0.0001 else Vector3.UP
			var k := 1.0
			for pl in planes:
				var d: float = dir.dot(pl[0])
				if d > float(pl[1]):
					k = minf(k, float(pl[1]) / maxf(d, 0.001))
			for rg in ridges:
				var rd: float = absf(dir.dot(rg[0]))
				k += float(rg[1]) * maxf(0.0, 1.0 - rd * 2.4)
			k = clampf(k, 0.42, 1.28)
			cache[key] = dir * k * el
		v[i] = cache[key]
	var st = SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for t in range(0, idx.size(), 3):
		var p0: Vector3 = v[idx[t]]; var p1: Vector3 = v[idx[t + 1]]; var p2: Vector3 = v[idx[t + 2]]
		var fn: Vector3 = (p2 - p0).cross(p1 - p0)
		var nrm: Vector3 = fn.normalized() if fn.length_squared() > 1e-10 else Vector3.UP
		for p in [p0, p1, p2]:
			var rad := clampf(p.length() / maxf(el.length() * 0.65, 0.1), 0.25, 1.0)
			st.set_color(Color(clampf(0.35 + rad * 0.65, 0.0, 1.0), 0.0, clampf((rad - 0.5) * 2.0, 0.0, 1.0), 0.5))
			st.set_normal(nrm)
			st.add_vertex(p)
	return st.commit()
func rocks_lib() -> Array:
	if _rock_meshes.is_empty():
		var names := ["scan_01_lo", "scan_03_lo", "frag_01_lo", "shard_01_lo"]
		for i in names.size():
			var loaded: Mesh = WR.mesh(names[i])
			if loaded != null and not WR.fallbacks.has(names[i]) and loaded.get_surface_count() > 0:
				_rock_meshes.append(loaded)
			else:
				_rock_meshes.append(rock_mesh(1000 + i * 77))
	return _rock_meshes
# Scattered instances: items = [[transform, smoulder], ...]
func scatter(parent: Node3D, mesh: Mesh, m: Material, items: Array) -> MultiMeshInstance3D:
	var mm = MultiMesh.new(); mm.transform_format = MultiMesh.TRANSFORM_3D; mm.use_custom_data = true; mm.mesh = mesh; mm.instance_count = items.size()
	for i in items.size():
		mm.set_instance_transform(i, items[i][0]); mm.set_instance_custom_data(i, Color(items[i][1], 0, 0, 0))
	var n = MultiMeshInstance3D.new(); n.multimesh = mm; n.material_override = m; n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(n); return n
func rand_basis(s: float) -> Basis:
	return Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)).scaled(Vector3.ONE * s)
func glow(parent: Node3D, col: Color, size: float, at: Vector3 = Vector3.ZERO, power: float = 2.0, gain: float = 1.0, pulse: float = 0.0) -> MeshInstance3D:
	var g = mi(quad(1, 1), mat("GLOW", {"col": col, "power": power, "gain": gain, "pulse": pulse}), at, Vector3.ONE * size)
	g.extra_cull_margin = size; parent.add_child(g); return g

# ---------------------------------------------------------------- sky and parallax layers
func sky(env: Environment, fac: String, seed_v: int) -> void:
	var t: Array = FLOOK.of(fac if FLOOK.has(fac) else "meridian")["nebula"]
	var m = mat("SKY", {"c1": t[0], "c2": t[1], "c3": t[2], "seed": float(seed_v % 97) * 1.37, "q": q})
	var s = Sky.new(); s.sky_material = m; s.radiance_size = Sky.RADIANCE_SIZE_128 if q > 0.5 else Sky.RADIANCE_SIZE_64; s.process_mode = Sky.PROCESS_MODE_QUALITY
	env.sky = s; env.background_mode = Environment.BG_SKY
func backdrop(parent: Node3D, fac: String, px_scale: float) -> void:
	# near stars on a shell round the chart: they slide against the sky as the camera moves
	var n = int((4200 if q > 0.5 else 1400) * float(approach["stars"]))
	var st = SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_POINTS)
	for i in n:
		var d = Vector3(rng.randfn(), rng.randfn() * 0.8, rng.randfn()).normalized()
		var r = rng.randf_range(260.0, 620.0)
		var t = rng.randf()
		var c = Color(0.65, 0.76, 1.0).lerp(Color(1.0, 0.86, 0.68), t)
		var b = pow(rng.randf(), 3.0)
		var strength = backdrop_k * (0.67 if region == "deep" else 1.0)
		st.set_color(Color(c.r * (0.25 + b) * strength, c.g * (0.25 + b) * strength, c.b * (0.25 + b) * strength, 0.4 + b * 0.9)); st.add_vertex(d * r)
	var pts = MeshInstance3D.new(); pts.mesh = st.commit(); pts.material_override = mat("STARPTS", {"px": px_scale}); pts.extra_cull_margin = 2000.0
	pts.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; parent.add_child(pts)
	# The directional sky owns the nebula across the entire view. Finite sheets
	# could end across the screen when panning or zooming past their bounds.

# ---------------------------------------------------------------- the Hollow Sun
# A black hole ringed by the accretion disc of the dead star (lore round 4), the same look as G4's dead-star board:
# a shadow with a thin bright photon ring, a tilted disc whose far side the lens bends over and under the shadow, and its
# glow as the warm light in the system. Issue 3614: no asteroid-belt debris ring around the star; "debris" is kept as an
# empty Node3D anchor for API compatibility.
# Returns {"root", "debris", "light", "body"}.
const DISC_TILT := -40.0     # degrees about x: the disc's near side rises toward the camera, close to edge-on, so the lens arcs read
func sun_core_radius(core_r: float) -> float:
	# Ryan's 2x pick (Dec 4 2026) is the battle sky only; the campaign map keeps its own scale so the route icons stay clear.
	return core_r * float(approach["sun_scale"])


func hollow_sun(parent: Node3D, core_r: float = 5.0, opts: Dictionary = {}) -> Dictionary:
	core_r = sun_core_radius(core_r)
	var stage := clampi(int(opts.get("stage", sector_no)), 1, 3)
	var stage_gain := float(HS.stage_spec(stage)["gain"])
	var q_str := String(opts.get("quality", "high" if q > 0.5 else "low"))
	var reduce_motion := bool(opts.get("reduce_motion", false))
	var reduce_flashing := bool(opts.get("reduce_flashing", false))
	# Issue 3114: share world.gd's lensed Hollow Sun body (black core, seam-free inner/outer accretion disc,
	# volumetric haze, gravitational lens + photon ring) at the campaign map's sector radius and tilt.
	var body := World.build_hollow_sun_body(parent, sun_pos, core_r, {
		"name": "HollowSun",
		"tilt_deg": DISC_TILT,
		"roll_deg": 6.0,
		"disc_inner_k": 1.2,
		"disc_outer_k": float(approach["disc_outer"]),
		"disc_seg": 192 if q_str != "low" else 96,
		"disc_rings": 16 if q_str != "low" else 8,
		"spin": 0.35,
		"disc_gain": 0.62 * stage_gain,
		"haze_gain": 0.35 * stage_gain,
		"arc_gain": 1.15 * stage_gain,
		"photon": lerpf(0.65, 1.0, stage_gain),
		"map_stage": stage,
		"outer_cap": Vector3(28.0, 33.5, 0.30) if stage == 3 else Vector3.ZERO,
		"quality": q_str,
		"reduce_motion": reduce_motion,
		"reduce_flashing": reduce_flashing,
		"use_local_t": true,
		"local_t": float(opts.get("local_t", 0.0)),
	})
	var root: Node3D = body["root"]
	if body["lens"] == null:
		# Low quality / gl_compatibility fallback: additive lensed arcs + shared photon ring without screen-texture copy.
		var low_gain := 1.15 * stage_gain
		var lz_mat := mat("BH_LENSED", {
			"r_shadow": 0.5,
			"gain": low_gain * (0.88 if reduce_flashing else 1.0),
			"exposure_gain": 1.0,
			"spin": 0.0 if reduce_motion else 0.3,
			"map_stage": stage,
			"use_local_t": 1.0,
			"local_t": float(opts.get("local_t", 0.0)),
		})
		lz_mat.remove_meta("map_mat")
		lz_mat.set_meta("base_gain", low_gain)
		var lz := mi(quad(1, 1), lz_mat, Vector3.ZERO, Vector3.ONE * core_r * 4.0)
		lz.extra_cull_margin = core_r * 4.0
		root.add_child(lz)
		body["materials"]["low_lens"] = lz_mat
	var low_q: bool = String(body["quality"]) == "low"
	var l = OmniLight3D.new(); l.light_color = Color(1.0, 0.62, 0.34); l.light_energy = 5.0; l.omni_range = 150.0; l.omni_attenuation = 0.55
	l.light_energy = approach["sun_energy"]
	l.light_color = approach["sun_color"]
	l.shadow_enabled = not low_q; l.shadow_blur = 2.0; l.shadow_bias = 0.08; l.shadow_normal_bias = 1.5   # High: soft shadows from the disc's light
	l.omni_shadow_mode = OmniLight3D.SHADOW_CUBE; root.add_child(l)
	# Issue 3614: keep an empty Node3D anchor so callers keep the same dictionary contract with zero asteroid-belt meshes around the Hollow Sun.
	var deb := Node3D.new(); deb.name = "debris"; root.add_child(deb)
	return {"root": root, "debris": deb, "light": l, "body": body}

# ---------------------------------------------------------------- orbits
func orbit(parent: Node3D, r: float, col: Color, w: float = 0.3, ticks: float = 0.0) -> MeshInstance3D:
	var o = mi(arc_mesh(r, w, 0.0, TAU, int(clamp(r * 4.0, 64, 360))), mat("ORBIT", {"col": col, "ticks": ticks}), Vector3(0, 0.02, 0) + Vector3(sun_pos.x, 0, sun_pos.z))
	o.extra_cull_margin = r; parent.add_child(o); return o
func orbit_arc(parent: Node3D, r: float, a0: float, a1: float, col: Color, w: float = 0.4) -> MeshInstance3D:
	var o = mi(arc_mesh(r, w, a0, a1, 32), mat("ORBIT", {"col": col, "fade_ends": 1.0}), Vector3(sun_pos.x, 0.03, sun_pos.z))
	parent.add_child(o); return o

# ---------------------------------------------------------------- bodies
func planet(parent: Node3D, pal: Array, radius: float, at: Vector3, with_atmo: bool = true, surface: ShaderMaterial = null) -> Node3D:
	var body = Node3D.new(); body.position = at; body.name = "body"; parent.add_child(body)
	var seg = 64 if q > 0.5 else 32
	var surface_seed := rng.randf() * 40.0 # Keep rotation, clouds and later stops on the same seed sequence.
	if surface == null and sector_world != null:
		surface = sector_world.surface_material((sun_pos - parent.global_position - at).normalized())
		var code := preload("res://world/world_planet.gd").SPHERE.replace("uniform float light = 1.0;", "uniform float light = 1.0;\nuniform float map_floor = 0.0;").replace("ALBEDO = col * light;", "ALBEDO = (col + ground * map_floor) * light;")
		surface.shader = ShaderKeep.of(code)
		surface.set_shader_parameter("map_floor", approach["planet_floor"])
		surface.set_shader_parameter("sun_col", approach["sun_color"])
	elif surface == null:
		surface = mat("PLANET", {"a": pal[1], "b": pal[2], "atmo": pal[3], "kind": float(pal[0]), "seed": surface_seed, "q": q, "sun_pos": sun_pos})
	surface.set_meta("map_mat", true)
	var p = mi(sphere(radius, seg, seg / 2), surface)
	p.name = "spin"; p.rotation = Vector3(deg_to_rad(rng.randf_range(-20, 20)), 0, deg_to_rad(rng.randf_range(-25, 25))); body.add_child(p)
	if q > 0.5: p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	if int(pal[0]) in [0, 1, 3]:   # a cloud layer drifting over rock, ocean and ice worlds
		var cl = mi(sphere(radius * 1.025, seg, seg / 2), mat("CLOUDS", {"cover": 0.5 if int(pal[0]) == 1 else 0.28, "seed": rng.randf() * 30.0, "q": q}))
		cl.name = "clouds"
		cl.rotation = p.rotation; p.add_child(cl); cl.rotation = Vector3.ZERO
	if with_atmo:
		var atmo_mi = mi(sphere(radius * 1.025, seg, seg / 2), mat("ATMO", {"atmo": pal[3], "sun_pos": sun_pos, "gain": 0.6 if int(pal[0]) == 5 else 1.0}))
		atmo_mi.name = "atmo"
		body.add_child(atmo_mi)
	if int(pal[0]) == 2 and rng.randf() < 0.55:   # rings round some gas giants
		var rg = mi(arc_mesh(radius * 1.75, radius * 0.9, 0.0, TAU, 96), mat("ORBIT", {"col": Color(pal[1].lerp(Color.WHITE, 0.3), 0.55)}))
		rg.rotation = Vector3(deg_to_rad(rng.randf_range(12, 28)), 0, deg_to_rad(rng.randf_range(-20, 20))); body.add_child(rg)
	return body
func moon(parent: Node3D, center: Vector3, orbit_r: float, radius: float) -> Node3D:
	var piv = Node3D.new(); piv.name = "moon"; piv.position = center; piv.rotation = Vector3(deg_to_rad(rng.randf_range(10, 24)), rng.randf() * TAU, 0); parent.add_child(piv)
	var pal = [5, Color(0.62, 0.6, 0.58), Color(0.3, 0.29, 0.28), Color(0.6, 0.6, 0.65)]
	var m = mi(sphere(radius, 32, 16), mat("PLANET", {"a": pal[1], "b": pal[2], "atmo": pal[3], "kind": 5.0, "seed": rng.randf() * 40.0, "q": q, "sun_pos": sun_pos}), Vector3(orbit_r, 0, 0))
	if q > 0.5: m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	piv.add_child(m)
	piv.add_child(mi(arc_mesh(orbit_r, 0.08, 0.0, TAU, 64), mat("ORBIT", {"col": Color(0.7, 0.78, 0.95, 0.35)})))
	return piv
# The one scale table's cloud puff (issue 710, R247; docs/playbooks/scale.md): a cloud's width is this factor times the
# bank's spread, so a region bank of spread 10 spans up to 66 map units (2 * spread + the widest puff).
const CLOUD_PUFF_MIN := 2.6
const CLOUD_PUFF_MAX := 4.6
var _cloud_materials: Array[ShaderMaterial] = []
var _reduce_flashing := false

# One system per map build. Cover regional banks, the landmark and individual stops.
func set_cloud_accessibility(reduce_flashing: bool) -> void:
	_reduce_flashing = reduce_flashing
	for material in _cloud_materials:
		material.set_shader_parameter("reduce_flashing", reduce_flashing)


func clouds(parent: Node3D, a: Color, b: Color, n: int, spread: float, at: Vector3, gain: float = 0.6, storm: float = 0.0) -> Node3D:
	var w = Node3D.new(); w.position = at; parent.add_child(w)
	for i in n:
		var s = rng.randf_range(CLOUD_PUFF_MIN, CLOUD_PUFF_MAX) * spread
		var c = mi(quad(1, 1), mat("CLOUD", {"a": a, "b": b, "gain": gain * rng.randf_range(0.7, 1.1), "seed": rng.randf() * 30.0, "storm": storm, "oct": 4.0 if q > 0.5 else 3.0}),
			Vector3(rng.randf_range(-1, 1) * spread, rng.randf_range(-0.3, 0.5) * spread, rng.randf_range(-1, 1) * spread), Vector3.ONE * s)
		var material: ShaderMaterial = c.material_override
		material.set_shader_parameter("reduce_flashing", _reduce_flashing)
		_cloud_materials.append(material)
		c.extra_cull_margin = s; w.add_child(c)
	return w
# rocks spread along the sun orbit through a stop (an asteroid field), plus a few big ones at the stop itself
func belt(parent: Node3D, theta: float, r: float, node_pos: Vector3, kind: int) -> void:
	var tints = [Color(0.24, 0.20, 0.17), Color(0.18, 0.19, 0.21), Color(0.24, 0.27, 0.31)]
	var lib = rocks_lib(); var n = 70 if q > 0.5 else 26
	for k in 2:
		var items = []
		for i in n / 2:
			var a = theta + rng.randfn() * (5.0 / r) * 1.4; var rr = r + rng.randfn() * 1.4
			var p = Vector3(cos(a) * rr, rng.randfn() * 0.4 + 0.6, -sin(a) * rr) - node_pos
			items.append([Transform3D(rand_basis(rng.randf_range(0.08, 0.34)), p), 0.0])
		for i in 3:
			items.append([Transform3D(rand_basis(rng.randf_range(0.5, 0.95)), Vector3(rng.randf_range(-1.6, 1.6), rng.randf_range(0.6, 1.8), rng.randf_range(-1.2, 1.2))), 0.0])
		scatter(parent, lib[(k + kind) % lib.size()], mat("ROCK", {"tint": tints[kind % 3], "metal": 0.1 if kind != 1 else 0.5}), items)

static func wreck_metal(fac: String, metal: float) -> float:
	return 0.0 if fac in ["chorus", "glasswrights"] else metal

# Share the same authored kit between the hull's torn edges and the loose pieces around it.
static func wreck_meshes(fac: String, kit_override = null) -> Array:
	var usable: Array = []
	if not (kit_override is Array) and fac != "":
		for entry in LIVING.faction_wreck_entries([fac]):
			var mesh := entry["mesh"] as Mesh
			if mesh != null and not (mesh is PrimitiveMesh) and mesh.get_surface_count() > 0:
				usable.append(mesh)
		if not usable.is_empty():
			return usable
	var pieces: Array = kit_override if kit_override is Array else LIVING.wreck_pieces_strict()
	for p in pieces:
		if p is Mesh and not (p is PrimitiveMesh) and (p as Mesh).get_surface_count() > 0:
			usable.append(p)
	return usable

func wreck_scraps(parent: Node3D, n: int, spread: float, tint: Color = Color(0.20, 0.19, 0.19), kit_override = null, fac := "") -> void:
	if n <= 0:
		return
	var usable := wreck_meshes(fac, kit_override)
	if usable.is_empty():
		return
	var rim_col := Color(1.0, 0.70, 0.34)
	var rim_k := 0.65 if region == "boneyard" else 0.45
	var mat_plate := mat("ROCK", {"tint": tint, "metal": wreck_metal(fac, 0.72), "ember": 0.0, "sun_pos": sun_pos, "rim_col": rim_col, "rim_strength": rim_k})
	var mat_frame := mat("ROCK", {"tint": tint.darkened(0.18), "metal": wreck_metal(fac, 0.78), "ember": 0.0, "sun_pos": sun_pos, "rim_col": rim_col, "rim_strength": rim_k * 0.92})
	# Use distinct Blender hull plates, broken frames, truss girders and torn hull sections (never asteroid rocks).
	var batch_count := usable.size()
	# Grave0, Grave1, etc. rotate through short draws without consuming the map RNG.
	var first := str(parent.name).hash() % batch_count if n < batch_count else 0
	var buckets: Array = []
	for b in batch_count:
		buckets.append([])
	for i in n:
		var ang := rng.randf() * TAU
		var dist := lerpf(spread * 0.35, spread * 1.15, pow(rng.randf(), 0.75))
		var pos := Vector3(cos(ang) * dist, rng.randf_range(-0.65, 1.35), sin(ang) * dist * 0.78)
		var sc := lerpf(0.20, 0.56, pow(rng.randf(), 1.4))
		var basis := Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU))
		var aspect := Vector3(rng.randf_range(0.85, 1.35), rng.randf_range(0.70, 1.15), rng.randf_range(0.75, 1.25))
		buckets[i % batch_count].append([Transform3D(basis.scaled(aspect * sc), pos), 1.0 if rng.randf() < 0.14 else 0.0])
	for b in batch_count:
		if not (buckets[b] as Array).is_empty():
			scatter(parent, usable[(first + b) % batch_count], mat_plate if b % 2 == 0 else mat_frame, buckets[b])
# the threat marker over a fight: a holographic diamond in the danger band's colour (set by map3d after the danger
# estimate), the enemy faction's light at its centre
func threat(parent: Node3D, at: Vector3, size: float, fac: String, elite: bool) -> MeshInstance3D:
	var L = look(fac)
	var m = mi(quad(1, 1), mat("THREAT", {"fac": L["light"], "elite": 1.0 if elite else 0.0, "phase": rng.randf() * 10.0}), at, Vector3.ONE * size)
	m.name = "bob"; m.extra_cull_margin = size; parent.add_child(m)
	return m
func halo(parent: Node3D, fac: String, radius: float, at: Vector3 = Vector3(0, 0.04, 0)) -> MeshInstance3D:
	var L = look(fac); var h = radius / 0.85
	var m = mi(flat(h * 2.0, h * 2.0), mat("HALO", {"col": L["light"], "col2": L["main"].lerp(L["light"], 0.4), "look": float(L["look"])}), at)
	m.extra_cull_margin = h; parent.add_child(m); return m
