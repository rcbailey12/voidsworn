extends SceneTree
# Exercise the imported scenes through the actual stop, pick and light-tier paths.
const GUARD := preload("res://tools/ci/check_guard.gd")
const Main := preload("res://main/main.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const Props := preload("res://ui/campaign/map3d_props.gd")
const System := preload("res://ui/campaign/map3d_system.gd")
const StaticCaches := preload("res://render/static_caches.gd")

class TestUI extends RefCounted:
	var C := {"RUN": {"sector": 1, "map": {"cols": [[], []], "fac": "sunward"}}}

var fails := 0


func _init() -> void:
	GUARD.arm(self, "map_props_4159_check")
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + label)


func _inspect(prop: Node3D, path: String) -> void:
	_check(ResourceLoader.exists(path, "PackedScene") and prop.scene_file_path == path, path + " imported scene")
	_check(not prop.has_meta("yard_emissions"), path + " root is not a yard")
	var assemblies := 0
	var lights := 0
	for node in prop.find_children("*", "", true, false):
		_check(not node.has_meta("yard_emissions"), path + " yard pick box on " + node.name)
		if not node is MeshInstance3D: continue
		_check(node.layers == 1, node.name + " starts on the map's full-light layer")
		var mesh: Mesh = node.mesh
		assemblies += 1
		_check(mesh is ArrayMesh and mesh.get_surface_count() == 1, node.name + " single authored surface")
		var data := mesh.surface_get_arrays(0)
		var colors: PackedColorArray = data[Mesh.ARRAY_COLOR]
		var low := 1.0
		var high := 0.0
		for color in colors:
			low = minf(low, color.r)
			high = maxf(high, color.r)
		var source := mesh.surface_get_material(0) as StandardMaterial3D
		_check(colors.size() == data[Mesh.ARRAY_VERTEX].size() and high - low > 0.05
			and node.get_active_material(0).vertex_color_use_as_albedo, node.name + " uses baked COLOR_0")
		if source.emission_enabled:
			lights += 1
			_check(node.material_override is StandardMaterial3D and node.material_override != source,
				node.name + " private emission")
	_check(assemblies == 3 and lights == 1, path + " three assemblies with one light")


func _run() -> void:
	var chart := Map3D.new()
	chart.ui = TestUI.new()
	chart.sys = System.new()
	chart.sys.rng = chart._rng
	chart.props = Props.new(chart.sys)
	chart.root3 = Node3D.new()
	root.add_child(chart.root3)
	var gate: Dictionary = chart.props.jump_gate(chart.root3)
	_inspect(gate.root, Props.JUMPGATE)
	_check(gate.waveguide.get_parent() == gate.inner, "waveguide rotates with its pivot")
	for id in ["first", "second"]:
		chart._add_node({"id": id, "type": "event", "col": 0, "y": 0.5})
	var stop: Dictionary = chart._nodes.first
	var beacon: Node3D = stop.obj.get_node("EventBeacon")
	_inspect(beacon, Props.EVENT_BEACON)
	for node in stop.obj.find_children("*", "MeshInstance3D", true, false):
		_check(not node.mesh is SphereMesh, "event has no sphere stand-in")
	var core: StandardMaterial3D = beacon.get_node("SignalCore").material_override
	var other: StandardMaterial3D = chart._nodes.second.obj.get_node("EventBeacon/SignalCore").material_override
	var full := core.emission_energy_multiplier
	for tier in [1, 2, 0]:
		chart._set_tier(stop, tier)
		var layer: int = [1, Map3D.LAYER_AHEAD, Map3D.LAYER_BEHIND][tier]
		for visual in stop.parts.vis:
			_check(visual.layers == layer and not (visual.layers & Map3D.LAYER_SCENERY), "event tier %d" % tier)
		_check(is_equal_approx(core.emission_energy_multiplier, full * Map3D.TIER_LIGHT[tier])
			and other != core and is_equal_approx(other.emission_energy_multiplier, full), "independent tier brightness")
	var bounds: AABB = stop.parts.aabb
	_check(bounds.size.x > 2.0 and bounds.size.length() < 5.0, "event uses beacon-sized pick bounds " + str(bounds))
	var spark_host := Node3D.new()
	chart.root3.add_child(spark_host)
	var spark_props := Props.new(chart.sys)
	chart.sys.rng.seed = 5072
	spark_props.sparks(spark_host, Vector3.ZERO, 1.8, 24)
	var min_period := INF
	for b in spark_props.blinkers:
		min_period = minf(min_period, float(b[2]))
	_check(spark_props.blinkers.size() == 24 and min_period >= 0.50,
		"welding sparks keep period >= 0.50 s (<= 2.0 Hz), got min %.3f s" % min_period)
	spark_props.update_blinkers(0.0, true)
	var steady_gains: Array[float] = []
	for b in spark_props.blinkers:
		steady_gains.append(float((b[0].material_override as ShaderMaterial).get_shader_parameter("gain")))
	spark_props.update_blinkers(0.37, true)
	var steady_ok := true
	for i in spark_props.blinkers.size():
		var gain := float((spark_props.blinkers[i][0].material_override as ShaderMaterial).get_shader_parameter("gain"))
		if not is_equal_approx(gain, 0.25) or not is_equal_approx(gain, steady_gains[i]):
			steady_ok = false
	_check(steady_ok, "update_blinkers steady mode holds constant gain")
	var first_spark: Array = spark_props.blinkers[0]
	spark_props.update_blinkers(float(first_spark[2]) * 10.01 - float(first_spark[1]), false)
	var pulse_gain := float((first_spark[0].material_override as ShaderMaterial).get_shader_parameter("gain"))
	_check(pulse_gain > 0.5, "update_blinkers active mode keeps weld pulse (%.2f)" % pulse_gain)
	spark_props.blinkers.clear()
	spark_host.free()
	chart.root3.free()
	chart.free()

	# Substitute wrong resource types in this process only. Each path must trip the export gate.
	var wrong_gate := Resource.new()
	var wrong_beacon := Resource.new()
	wrong_gate.take_over_path(Props.JUMPGATE)
	wrong_beacon.take_over_path(Props.EVENT_BEACON)
	var bad := Main.check_runtime_assets()
	for path in [Props.JUMPGATE, Props.EVENT_BEACON]:
		_check(bad.has("missing or invalid PackedScene: " + path), "runtime check covers " + path)
	StaticCaches.clear_all()
	print("MAP_PROPS_4159 fails=", fails)
	quit(1 if fails else 0)
