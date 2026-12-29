extends SceneTree
## Issue 4760 (Pack 2 F1a): where the Shipyard plan bay puts each gun's pins, leader and card. Nothing on screen uses it yet.
##   1. Mounts: a hand-built hull gives exact places, port above starboard, through a turned turret and a scaled hull.
##   2. Gun ids: a point named for another gun is not used. That gun gets an outline pin on its own side.
##   3. Cache: a fresh, a cached and a still-drawing picture carry the same pins, and nobody can edit the kept ones.
##   4. Bounds: no pin leaves the picture, with every installed model's mounts and with muzzles past each edge.
##   5. Layout: all 52 hulls at three bay sizes and four text sizes, and the scales between them, with outline pins and with real
##      mounts. No card meets a card, the ship's name, the ship or the edge, every leader reaches every mount of its gun, and no
##      leader touches another leader or another gun's card.
##   6. Bay off: the arc diagram's geometry is main's (8788f6507c) for every hull, and turning the bay on and off leaves it so.
##   7. None of it changes the run or the save.

const CheckGuard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Yard := preload("res://ui/campaign/shipyard_portrait.gd")
const Diagram := preload("res://ui/theme/shipyard_diagram.gd")
const ShipView := preload("res://render/ship_view.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")

const PIXELS := Vector2i(1024, 512)
const BAYS := [Vector2(1148, 972), Vector2(1021, 760), Vector2(705, 900)]
const SCALES := [0.9, 1.0, 1.15, 1.3]   # the four text sizes in Settings
## Every installed model a hull wears and all of its gun points, as ShipView fits them on the picture, read on Dec 26 2026:
## {model: {"<slot>_<gun>_<arc>": [[x, y], ...]}}. The three strike craft are left out: each craft of a wing carries its own.
## V1b_r_23 is as the game reads it: its file has both deck turrets under slot 2 (issue 4811, _check_gun_ids).
const MODELS := {
	"B16_23": {"0_bioplasma_F": [[0.919, 0.404]], "1_bioplasma_F": [[0.919, 0.602]], "2_tendril_T": [[0.577, 0.513], [0.573, 0.498], [0.582, 0.499]],
		"3_spores_T": [[0.689, 0.507], [0.529, 0.507], [0.348, 0.507]]},
	"B19_11": {"0_bioplasma_F": [[0.883, 0.478]], "1_tendril_T": [[0.512, 0.497], [0.513, 0.459]]},
	"B20_11": {"0_bioplasma_T": [[0.659, 0.489], [0.483, 0.564]], "1_bioplasma_F": [[0.914, 0.515]], "2_torp_F": [[0.966, 0.519]]},
	"B21_11": {"0_tendril_T": [[0.661, 0.059], [0.661, 0.941], [0.474, 0.135], [0.473, 0.9], [0.304, 0.218], [0.304, 0.797]],
		"1_tendril_F": [[0.917, 0.341]], "2_bioplasma_F": [[0.917, 0.668]]},
	"B22_11": {"0_bioplasma_F": [[0.938, 0.495]], "1_spores_T": [[0.584, 0.56], [0.575, 0.56], [0.606, 0.525]]},
	"C13s_23": {"0_autocannon_T": [[0.706, 0.545], [0.706, 0.489]]},
	"C14s_23": {"0_torp_F": [[0.963, 0.591], [0.963, 0.557], [0.963, 0.574]],
		"1_scatter_T": [[0.696, 0.66], [0.709, 0.622], [0.378, 0.669], [0.393, 0.634]]},
	"C15s_23": {"0_scatter_P": [[0.795, 0.218], [0.782, 0.189], [0.492, 0.149], [0.481, 0.118]],
		"1_scatter_S": [[0.782, 0.811], [0.795, 0.782], [0.481, 0.856], [0.492, 0.824]],
		"2_torp_F": [[0.627, 0.544], [0.627, 0.5], [0.627, 0.456], [0.623, 0.544], [0.623, 0.5], [0.623, 0.456]],
		"3_flak_T": [[0.3, 0.522], [0.3, 0.478], [0.527, 0.481], [0.527, 0.519]]},
	"C16s_23": {"0_turret_T": [[0.817, 0.604], [0.817, 0.562]], "1_turret_T": [[0.313, 0.509], [0.313, 0.469]]},
	"C19_51": {"0_scatter_P": [[0.825, 0.211], [0.816, 0.179], [0.691, 0.195], [0.68, 0.165], [0.556, 0.18], [0.544, 0.151]],
		"1_scatter_S": [[0.816, 0.822], [0.825, 0.79], [0.68, 0.837], [0.691, 0.806], [0.544, 0.85], [0.556, 0.821]],
		"2_htorp_F": [[0.62, 0.575], [0.62, 0.538], [0.62, 0.501], [0.62, 0.464], [0.62, 0.426], [0.617, 0.575], [0.617, 0.538], [0.617, 0.501], [0.617, 0.464], [0.617, 0.426]],
		"3_flak_T": [[0.732, 0.482], [0.732, 0.519], [0.32, 0.522], [0.32, 0.479]]},
	"D20_23": {"0_nlance_F": [[0.958, 0.5]], "1_torp_F": [[0.826, 0.531], [0.826, 0.469]]},
	"D21_23": {"0_gauss_T": [[0.76, 0.512], [0.76, 0.488]], "1_gauss_T": [[0.456, 0.512], [0.456, 0.488]], "2_doom_F": [[0.914, 0.5]],
		"3_gsentry_T": [[0.185, 0.508], [0.185, 0.492]]},
	"D22_23": {"0_gauss_T": [[0.621, 0.51], [0.621, 0.49]], "1_gauss_T": [[0.462, 0.51], [0.462, 0.49]], "2_doom_F": [[0.917, 0.5]],
		"3_flak_T": [[0.291, 0.517], [0.293, 0.508], [0.294, 0.5], [0.293, 0.492], [0.291, 0.483]]},
	"D9_23": {"0_gauss_T": [[0.254, 0.514], [0.254, 0.486]]},
	"E15": {"0_gauss_T": [[0.435, 0.323]], "1_gauss_T": [[0.435, 0.673]], "2_doom_F": [[0.872, 0.401]], "3_doom_F": [[0.872, 0.595]],
		"4_gsentry_T": [[0.657, 0.502], [0.657, 0.493]]},
	"H10_23": {"0_hturbo_P": [[0.651, 0.113], [0.635, 0.091]], "1_hturbo_S": [[0.635, 0.909], [0.651, 0.887]], "2_ion_F": [[0.957, 0.5]],
		"3_flak_T": [[0.711, 0.335], [0.716, 0.347], [0.716, 0.653], [0.711, 0.665]]},
	"H4_11": {"0_hturbo_P": [[0.427, 0.143], [0.414, 0.129]], "1_hturbo_S": [[0.414, 0.871], [0.427, 0.857]],
		"2_turbo_T": [[0.436, 0.511], [0.436, 0.489]], "3_ion_F": [[0.948, 0.5]], "4_flak_T": [[0.239, 0.506], [0.239, 0.494]]},
	"H7_23": {"0_laser_F": [[0.984, 0.528], [0.984, 0.472]], "1_flak_T": [[0.449, 0.531], [0.449, 0.5], [0.449, 0.469]]},
	"H8_23": {"0_ion_F": [[0.945, 0.5]], "1_turbo_T": [[0.871, 0.53], [0.871, 0.47]], "2_torp_F": [[0.984, 0.298], [0.984, 0.702]]},
	"H9_23": {"0_turbo_T": [[0.717, 0.262], [0.717, 0.223]], "1_turbo_T": [[0.717, 0.777], [0.717, 0.738]], "2_ion_F": [[0.961, 0.5]]},
	"I11_37": {"0_shard_F": [[0.984, 0.497], [0.984, 0.514], [0.984, 0.481]], "1_startorp_F": [[0.702, 0.497]]},
	"I14_23": {"0_shard_F": [[0.984, 0.5], [0.984, 0.52], [0.984, 0.48]]},
	"I15_11": {"0_pulsar_F": [[0.985, 0.269]], "1_pulsar_F": [[0.985, 0.73]], "2_turret_T": [[0.639, 0.5]]},
	"I16_11": {"0_pulsar_F": [[0.985, 0.5]], "1_turret_T": [[0.37, 0.5]]},
	"I8_37": {"0_pulsar_F": [[0.985, 0.324]], "1_pulsar_F": [[0.985, 0.669]], "2_pulsar_T": [[0.282, 0.496]], "3_turret_T": [[0.507, 0.496]],
		"4_flak_T": [[0.733, 0.496]]},
	"V14_23": {"0_autocannon_F": [[0.908, 0.5], [0.908, 0.508], [0.908, 0.492]],
		"1_flak_T": [[0.439, 0.295], [0.434, 0.274], [0.434, 0.726], [0.439, 0.705]]},
	"V15_37": {"0_torp_F": [[0.774, 0.459], [0.774, 0.541]], "1_turret_T": [[0.579, 0.316], [0.579, 0.684]]},
	"V16_37": {"0_battery_P": [[0.604, 0.226], [0.518, 0.222], [0.432, 0.217], [0.346, 0.211]],
		"1_battery_S": [[0.604, 0.774], [0.518, 0.778], [0.432, 0.783], [0.346, 0.789]], "2_lance_F": [[0.915, 0.5]]},
	"V17_37": {"0_hbattery_P": [[0.646, 0.146], [0.578, 0.139], [0.51, 0.133], [0.442, 0.126], [0.374, 0.12]],
		"1_hbattery_S": [[0.646, 0.854], [0.578, 0.861], [0.51, 0.867], [0.442, 0.874], [0.374, 0.88]], "2_lance_F": [[0.919, 0.5]],
		"3_flak_T": [[0.551, 0.384], [0.551, 0.367], [0.551, 0.633], [0.551, 0.616]]},
	"V18_51": {"0_turret_T": [[0.741, 0.397], [0.741, 0.603]], "1_flak_T": [[0.513, 0.36], [0.513, 0.339], [0.513, 0.661], [0.513, 0.64]]},
	"V1b_r_23": {"0_hbattery_P": [[0.628, 0.253], [0.579, 0.253], [0.531, 0.251], [0.482, 0.249], [0.433, 0.244]],
		"1_hbattery_S": [[0.628, 0.747], [0.579, 0.747], [0.531, 0.749], [0.482, 0.751], [0.433, 0.756]], "2_turret_T": [[0.665, 0.398]],
		"3_flak_T": [[0.546, 0.381], [0.541, 0.364], [0.541, 0.636], [0.546, 0.619]], "4_turret_T": [[0.665, 0.602]]},
	"d_harvester_t": {"0_gauss_T": [[0.456, 0.512], [0.456, 0.488]], "1_doom_T": [[0.733, 0.5]], "2_gsentry_T": [[0.185, 0.508], [0.185, 0.492]]},
	"d_jackal_h": {"0_nlance_F": [[0.958, 0.5]], "1_torp_F": [[0.826, 0.531], [0.826, 0.469]], "2_gsentry_T": [[0.215, 0.509], [0.215, 0.491]]},
	"d_scythe_s": {"0_gauss_T": [[0.254, 0.514], [0.254, 0.486]], "1_gsentry_T": [[0.231, 0.492], [0.231, 0.508]]},
}
## Issue 5084 (Spec M2): shifted-slot real mounts recovered on shared variants via unclaimed same-weapon fallback.
const RECOVERED_VARIANT_SLOTS := {
	"h_vanguard_g": {3: ["2_ion_F"]},
	"c_hulk_g": {2: ["0_turret_T", "1_turret_T"]},
	"i_song_w": {1: ["2_turret_T"]},
	"vs_penitent_l": {0: ["2_lance_F"], 2: ["0_battery_P", "1_battery_S"]},
	"b_razor_e": {1: ["2_bioplasma_F"]},
}

var C := Campaign.new()
var fails := 0
var done := []   # sections that ran to their end


## Counts the word pass, which the bay must skip.
class WordSpy extends Diagram:
	var words := 0

	func _draw_callouts(_lay: Dictionary, _stroke: float, _guns: Array) -> void:
		words += 1


func _init() -> void:
	CheckGuard.arm(self, "yard_pins_check")


func _initialize() -> void: _run.call_deferred()


func _run() -> void:
	var err := C.load_tables()
	if not err.is_empty(): printerr("FAIL " + err); quit(1); return
	C.fixed_clock = true
	C.seed_rng(4760)
	C.newRun("vex", "sunward")
	var ships := {}
	for tpl: String in C.HULLS: ships[tpl] = C.newShip(tpl)
	var before := JSON.stringify(C.RUN) + JSON.stringify(C.META)

	_check_mounts()
	_check_gun_ids(ships)
	_check_ship_view(C.derive(ships["h_dominion"])["weapons"])
	_check_cache(ships)
	var real := _check_bounds(ships)
	_check_layouts(ships, real)
	_check_many_guns()
	await _check_bay_off(ships)

	check(JSON.stringify(C.RUN) + JSON.stringify(C.META) == before, "the run and the save are as they were")
	check(done == ["mounts", "ids", "view", "cache", "bounds", "layouts", "many", "off"], "every section ran to its end %s" % [done])
	StaticCaches.clear_all()
	print("Yard pins 4760: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)


## A hull at twice its size and one unit forward, as ShipView fits one. Two muzzles hang under a turret turned a quarter left.
func _hand_hull() -> Node3D:
	var world := Node3D.new()
	var hull := Node3D.new()
	hull.scale = Vector3.ONE * 2.0
	hull.position = Vector3(1, 0, 0)
	world.add_child(hull)
	var turret := _point(hull, "turret_0", Vector3(-2, 1, -1))
	turret.rotation.y = PI / 2.0
	_point(turret, "hp_w3_turret_T_0", Vector3(0, 0, -1))
	_point(turret, "hp_w3_turret_T_1", Vector3(0.5, 0, -1))
	_point(hull, "hp_w0_battery_P_0", Vector3(1.5, 0.5, -2))
	_point(hull, "hp_w1_battery_S_0", Vector3(1.5, 0.5, 1))
	_point(hull, "hp_w2_lance_F_0", Vector3(5, 0, -0.5))
	_point(hull, "hp_eng_0", Vector3(-5, 0, 0))
	_point(hull, "hp_w2_lance_F", Vector3(3, 0, 0))   # no number: not a mount
	return world


func _point(parent: Node3D, label: String, at: Vector3) -> Node3D:
	var node := Node3D.new()
	node.name = label
	node.position = at
	parent.add_child(node)
	return node


## The places are worked out by hand from the tree above: center (2, 5, -1), 20 wide and 10 tall.
func _check_mounts() -> void:
	var want := {0: [Vector2(0.6, 0.2)], 1: [Vector2(0.6, 0.8)], 2: [Vector2(0.95, 0.5)], 3: [Vector2(0.15, 0.4), Vector2(0.15, 0.3)]}
	var world := _hand_hull()
	var hull := world.get_child(0) as Node3D
	for where in ["out of the tree", "in the tree"]:
		if where == "in the tree": root.add_child(world)
		var got := Yard.pins_of(hull, Vector3(2, 5, -1), 20.0, 0.5)
		check(got.size() == 4, "%s: four guns have mounts (%s)" % [where, got])
		for slot: int in want:
			check(_same(got.get(slot, []), want[slot]), "%s: slot %d is at %s (%s)" % [where, slot, want[slot], got.get(slot)])
	var square := Yard.pins_of(hull, Vector3(2, 5, -1), 20.0, 1.0)
	check(_same(square[0], [Vector2(0.6, 0.35)]), "a square picture is as tall as it is wide (%s)" % [square[0]])
	world.free()
	done.append("mounts")


func _check_gun_ids(ships: Dictionary) -> void:
	var world := _hand_hull()
	var hull := world.get_child(0) as Node3D
	var guns := [{"id": "battery", "arc": "P"}, {"id": "scatter", "arc": "S"}, {"id": "lance", "arc": "F"}, {"id": "turret", "arc": "T"}, {"id": "flak", "arc": "T"}]
	var got := Yard.pins_of(hull, Vector3(2, 5, -1), 20.0, 0.5, guns)
	var outline := Yard.pins_of(null, Vector3.ZERO, 1.0, 0.5, guns)
	check(_same(got[0], [Vector2(0.6, 0.2)]) and got[3].size() == 2, "guns that match keep their mounts")
	check(not _same(got[1], [Vector2(0.6, 0.8)]) and got[1] == outline[1] and got[1][0].y > 0.5, "a scatter gun does not take a battery's mount (%s)" % [got[1]])
	check(got.size() == 5 and got[4].size() == 1, "a gun added after the hull was built still has a pin")
	# The Hulk variant wears the plain Hulk, whose first two mounts are turrets. It carries scatter guns there.
	var variant: Array = C.derive(ships["c_hulk_g"])["weapons"]
	var plain: Array = C.derive(ships["c_hulk"])["weapons"]
	var hulk := Node3D.new()
	for i in 2: _point(hulk, "hp_w%d_%s_T_0" % [i, plain[i]["id"]], Vector3(3 - i * 5, 0, 0))
	check(Yard.pins_of(hulk, Vector3.ZERO, 20.0, 0.5, plain)[0][0].is_equal_approx(Vector2(0.65, 0.5)), "the plain hull keeps its mounts")
	var pins := Yard.pins_of(hulk, Vector3.ZERO, 20.0, 0.5, variant)
	check(pins[0][0].y < 0.5 and pins[1][0].y > 0.5 and pins.size() == 3, "the variant's port gun is above its starboard gun (%s)" % [pins])
	check(pins[2].size() == 2 and _same(pins[2], [Vector2(0.65, 0.5), Vector2(0.4, 0.5)]),
		"c_hulk_g slot 2 claims both unclaimed dorsal turret mounts (%s)" % [pins[2]])
	hulk.free()
	world.free()
	# The Daybreak's file has both deck turrets under slot 2, with their sockets named T1 and T2. The second is gun 4.
	var deck := Node3D.new()
	for i in 2:
		var turret := _point(deck, "turret_%d" % (i + 2), Vector3(3, 1, [-2, 2][i]))
		_point(turret, "hp_w2_turret_T_%d" % i, Vector3(1, 0, 0)).set_meta("extras", {"slot": 2, "weapon": "turret", "socket": "T%d" % (i + 1)})
	var five: Array = C.derive(ships["ascendant"])["weapons"]
	var own := Yard.pins_of(deck, Vector3.ZERO, 20.0, 0.5, five, "V1b_r_23")
	check(_same(own[2], [Vector2(0.7, 0.3)]) and _same(own[4], [Vector2(0.7, 0.7)]), "each Daybreak deck turret has its own pin (%s)" % [own])
	var other := Yard.pins_of(deck, Vector3.ZERO, 20.0, 0.5, five, "V18_51")
	check(other[2].size() == 2, "another hull keeps both turrets on the slot its file names (%s)" % [other])
	deck.free()
	# Issue 5084 (Spec M2): shifted-slot shared variants recover unclaimed same-weapon mounts (exact arc first), never double-claiming.
	var song_hull := _model(MODELS["I15_11"])
	var song_pins := Yard.pins_of(song_hull, Vector3.ZERO, 20.0, 0.5, C.derive(ships["i_song_w"])["weapons"])
	song_hull.free()
	check(_same(song_pins[1], [Vector2(0.639, 0.5)]), "i_song_w slot 1 claims I15_11 2_turret_T (%s)" % [song_pins[1]])
	var van_hull := _model(MODELS["H9_23"])
	var van_pins := Yard.pins_of(van_hull, Vector3.ZERO, 20.0, 0.5, C.derive(ships["h_vanguard_g"])["weapons"])
	van_hull.free()
	check(_same(van_pins[3], [Vector2(0.961, 0.5)]), "h_vanguard_g slot 3 claims H9_23 2_ion_F (%s)" % [van_pins[3]])
	var pen_hull := _model(MODELS["V16_37"])
	var pen_pins := Yard.pins_of(pen_hull, Vector3.ZERO, 20.0, 0.5, C.derive(ships["vs_penitent_l"])["weapons"])
	pen_hull.free()
	var pen_bat := _vecs(MODELS["V16_37"]["0_battery_P"])
	pen_bat.append_array(_vecs(MODELS["V16_37"]["1_battery_S"]))
	check(_same(pen_pins[0], [Vector2(0.915, 0.5)]) and not _same(pen_pins[1], pen_pins[0]),
		"vs_penitent_l slot 0 claims V16_37 2_lance_F without slot 1 double-claiming it (%s)" % [pen_pins])
	check(pen_pins[2].size() == 8 and _same(pen_pins[2], pen_bat),
		"vs_penitent_l slot 2 claims all 8 broadside battery mounts (%s)" % [pen_pins[2]])
	var raz_hull := _model(MODELS["B21_11"])
	var raz_pins := Yard.pins_of(raz_hull, Vector3.ZERO, 20.0, 0.5, C.derive(ships["b_razor_e"])["weapons"])
	raz_hull.free()
	check(_same(raz_pins[1], [Vector2(0.917, 0.668)]) and _same(raz_pins[0], [Diagram.ARC_PIN["T"]]),
		"b_razor_e slot 1 claims exact-arc B21_11 2_bioplasma_F while slot 0 stays a disjoint outline pin (%s)" % [raz_pins])
	done.append("ids")


## The same reading on a real ShipView, which scales, centers and lifts the hull it loads.
func _check_ship_view(guns: Array) -> void:
	var model := Node3D.new()
	var shape := BoxMesh.new()
	shape.size = Vector3(10.0, 2.0, 3.0)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shape.get_mesh_arrays())
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.position = Vector3(4, 1, 2)   # off its own origin, so the centering counts
	model.add_child(part)
	_point(model, "hp_w0_hturbo_P_0", Vector3(6, 1, 0.5))
	_point(model, "hp_w1_hturbo_S_0", Vector3(6, 1, 3.5))
	_point(model, "hp_w2_ion_F_0", Vector3(9, 1, 2))
	for node in model.get_children(): node.owner = model
	var packed := PackedScene.new()
	var path := "user://yard_pins_4760.scn"
	check(packed.pack(model) == OK and ResourceSaver.save(packed, path) == OK, "hull fixture")
	model.free()
	var manifest := ShipView.manifest()
	var saved := manifest.duplicate(true)
	manifest.clear()
	manifest["ships"] = {"h_dominion": {"res": path, "src": "yard pins fixture"}}
	var view := ShipView.new()
	root.add_child(view)
	view.setup({"id": "pins", "fac": "meridian", "cls": "Battleship", "tpl": "h_dominion", "facing": 0}, Vector3.ZERO)
	var got := Yard.pins_of(view.hull, view.visual_position(), view.L * 1.03, 0.5, guns)
	check(view.hull_res == path, "ShipView shows the fixture")
	for row in [[0, Vector2(0.69417, 0.20874)], [1, Vector2(0.69417, 0.79126)], [2, Vector2(0.98544, 0.5)]]:
		check(got[row[0]].size() == 1 and got[row[0]][0].distance_to(row[1]) < 0.001, "ShipView slot %d is at %s (%s)" % [row[0], row[1], got[row[0]]])
	view.free()
	manifest.clear()
	manifest.merge(saved)
	DirAccess.remove_absolute(path)
	done.append("view")


func _check_cache(ships: Dictionary) -> void:
	Yard.clear_static()
	var bare := 0
	for tpl: String in ships:
		var guns: Array = C.derive(ships[tpl])["weapons"]
		var pins: Dictionary = Yard.make_topdown(root, C, ships[tpl], PIXELS)["pins"]
		for i in guns.size():
			var at: Vector2 = pins[i][0] if pins.has(i) else Vector2(-1, -1)
			var arc := str(guns[i]["arc"])
			if not Rect2(0, 0, 1, 1).has_point(at) or (arc == "P" and at.y >= 0.5) or (arc == "S" and at.y <= 0.5) or (arc == "F" and at.x <= 0.5): bare += 1
	check(ships.size() == 52 and bare == 0, "every gun of all 52 hulls has a pin on its own side with no picture (%d do not)" % bare)

	var ship: Dictionary = ships["penitent"]
	var code := str(Yard._resolve_code(C, ship)["code"])
	var key := Yard.cache_key("topdown", "penitent", code, PIXELS)
	var world := _hand_hull()
	var guns: Array = C.derive(ship)["weapons"]
	var mounts := Yard.pins_of(world.get_child(0) as Node3D, Vector3(2, 5, -1), 20.0, 0.5, guns)
	world.free()
	for stage in ["outline", "mounts"]:
		Yard.clear_static()
		if stage == "mounts": Yard._pins[key] = mounts.duplicate(true)
		var fresh: Dictionary = Yard.make_topdown(root, C, ship, PIXELS)
		var want: Dictionary = fresh["pins"].duplicate(true)
		check(fresh["texture"] == null and want.size() == 3 and (stage == "outline" or want == mounts), stage + ": the first visit has every pin")
		var vp := SubViewport.new()
		root.add_child(vp)
		Yard._schedule_snapshot(key, vp, {"code": code, "installed": true, "texture": vp.get_texture(), "viewport": vp, "cached": false, "pins": fresh["pins"]})
		var drawing: Dictionary = Yard.make_topdown(root, C, ship, PIXELS)
		check(drawing["viewport"] == vp and drawing.get("pins") == want, stage + ": a picture still being drawn has the same pins")
		Yard._pending_snapshots.clear()
		vp.free()
		Yard.put_cached(key, ImageTexture.create_from_image(Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)))
		var again: Dictionary = Yard.make_topdown(root, C, ship, PIXELS)
		check(bool(again.get("cached", false)) and again.get("pins") == want, stage + ": the second visit has the same pins")
		check(Yard._reuse_cached_or_pending(key, code).get("pins") == want, stage + ": so does the cache itself")
		again.get("pins", {}).clear()
		check(Yard.make_topdown(root, C, ship, PIXELS).get("pins") == want, stage + ": clearing one visit's pins leaves the kept ones")
	var other := ImageTexture.create_from_image(Image.create_empty(4, 4, false, Image.FORMAT_RGBA8))
	Yard.put_cached("another", other, 1)
	check(not Yard._pins.has(key), "a picture dropped from the cache takes its pins with it")
	Yard.make_topdown(root, C, ship, PIXELS)
	Yard.clear_static()
	check(Yard._pins.is_empty(), "closing clears the pins")
	done.append("cache")


## A hull with these named points, on a picture 20 wide and 10 tall around the origin.
func _model(points: Dictionary) -> Node3D:
	var hull := Node3D.new()
	for label: String in points:
		for i in points[label].size():
			_point(hull, "hp_w%s_%d" % [label, i], Vector3((points[label][i][0] - 0.5) * 20.0, 1, (points[label][i][1] - 0.5) * 10.0))
	return hull


## Reads every hull's mounts as the game does, off the model it wears, and gives {hull: pins} for the hulls that have any.
func _check_bounds(ships: Dictionary) -> Dictionary:
	var real := {}
	var mounts := 0
	var off := []
	for tpl: String in ships:
		var guns: Array = C.derive(ships[tpl])["weapons"]
		var model: String = tpl if MODELS.has(tpl) else str(Yard._resolve_code(C, ships[tpl])["code"])
		var points: Dictionary = MODELS.get(model, {})
		var hull := _model(points)
		var pins := Yard.pins_of(hull, Vector3.ZERO, 20.0, 0.5, guns)
		hull.free()
		var matched := {}
		var claimed := {}
		for label: String in points:
			var slot := label.to_int()
			if slot >= guns.size() or label != "%d_%s_%s" % [slot, guns[slot]["id"], label.right(1)]: continue
			var want := _vecs(points[label])
			matched[slot] = want
			claimed[slot] = true
			real[tpl] = pins
			mounts += want.size()
			if not _same(pins.get(slot, []), want): off.append("%s gun %d moved" % [tpl, slot])
		if RECOVERED_VARIANT_SLOTS.has(tpl):
			var rec: Dictionary = RECOVERED_VARIANT_SLOTS[tpl]
			for rec_slot: int in rec:
				var rec_want: Array[Vector2] = []
				for rec_label: String in rec[rec_slot]:
					if not points.has(rec_label) or claimed.has(rec_label.to_int()):
						off.append("%s recovered gun %d missing or already claimed %s" % [tpl, rec_slot, rec_label])
						continue
					claimed[rec_label.to_int()] = true
					rec_want.append_array(_vecs(points[rec_label]))
				matched[rec_slot] = rec_want
				real[tpl] = pins
				mounts += rec_want.size()
				if not _same(pins.get(rec_slot, []), rec_want): off.append("%s recovered gun %d moved" % [tpl, rec_slot])
		var expected := Diagram.fill_pins(guns, matched)
		for gi in guns.size():
			if not _same(pins.get(gi, []), expected.get(gi, [])):
				off.append("%s gun %d unexpected pin %s" % [tpl, gi, pins.get(gi, [])])
		for slot: int in pins:
			for p: Vector2 in pins[slot]:
				if not _inside(p): off.append("%s gun %d at %s" % [tpl, slot, p])
	check(real.size() == 48 and mounts == 304 and off.is_empty(), "%d hulls keep all %d real mounts, inside the picture (%s)" % [real.size(), mounts, off])
	# The Ark's two fore pulsars stand past the bow when it is measured without its saved fit bounds.
	var points: Dictionary = MODELS["I8_37"].duplicate(true)
	points["0_pulsar_F"] = [[1.01, 0.32]]
	points["1_pulsar_F"] = [[1.01, 0.67]]
	var ark := _model(points)
	var guns: Array = C.derive(ships["i_boss"])["weapons"]
	var pins := Yard.pins_of(ark, Vector3.ZERO, 20.0, 0.5, guns)
	ark.free()
	for slot in 2:
		var y: float = [0.32, 0.67][slot]
		check(pins[slot].size() == 1 and _inside(pins[slot][0]) and pins[slot][0].x > 0.97 and absf(pins[slot][0].y - y) < 0.001, "i_boss gun %d past the bow is just inside the picture (%s)" % [slot, pins[slot]])
	for size: Vector2 in BAYS:
		for k: float in SCALES:
			var fault := _fault(guns, pins, Rect2(Vector2.ZERO, size), Diagram.bay_ship(size, true, k), k)
			check(fault.is_empty(), "i_boss past the bow is clear at %s @%.2f (%s)" % [size, k, fault])
	var wide := _model({"0_flak_T": [[-0.2, 0.5], [0.5, -0.4], [0.5, 1.4], [1.0, 0.0]]})
	var edges: Array = Yard.pins_of(wide, Vector3.ZERO, 20.0, 0.5)[0]
	wide.free()
	check(edges.size() == 4 and edges.all(_inside), "a muzzle past any edge keeps its pin inside it (%s)" % [edges])
	done.append("bounds")
	return real


func _inside(p: Vector2) -> bool:
	return p.x > 0.0 and p.y > 0.0 and p.x < 1.0 and p.y < 1.0


func _check_layouts(ships: Dictionary, real: Dictionary) -> void:
	var bad := {}
	var n := 0
	var steps := range(55, 135, 5).map(func(pc: int) -> float: return pc / 100.0)   # 0.55 is Small text in the smallest window
	check(SCALES.all(func(k: float) -> bool: return k in steps), "every text size is in the sweep")
	for tpl: String in ships:
		var guns: Array = C.derive(ships[tpl])["weapons"]
		for pins: Dictionary in [{}, real[tpl]] if real.has(tpl) else [{}]:
			for size: Vector2 in BAYS + [Vector2(780, 900)]:   # wide enough for a big ship, too narrow to stand cards beside it
				for k: float in steps:
					n += 1
					var box := Rect2(Vector2(345, 93), size)
					var ship := Diagram.bay_ship(size, guns.any(func(g: Dictionary) -> bool: return not str(g["arc"]) in ["P", "S"]), k)
					ship.position += box.position
					var fault := _fault(guns, pins, box, ship, k)
					if not fault.is_empty(): bad["%s %s @%.2f%s" % [tpl, size, k, "" if pins.is_empty() else " real"]] = fault
	check(n == (52 + 48) * 4 * 16 and bad.is_empty(), "%d layouts are clear (%d are not: %s)" % [n, bad.size(), str(bad).left(600)])
	# Two combs want the same space here. A leader once left out the mounts that would cross the other gun's lane.
	for row in [["c_boss", 3, 4, 1.15], ["b_spitter_s", 0, 2, 1.2]]:
		var guns: Array = C.derive(ships[row[0]])["weapons"]
		var ship := Diagram.bay_ship(BAYS[2], true, row[3])
		var got: Dictionary = Diagram.pin_layout(guns, real[row[0]], Rect2(Vector2.ZERO, BAYS[2]), ship, row[3])[row[1]]
		var hit: int = real[row[0]][row[1]].filter(func(uv: Vector2) -> bool: return ship.position + uv * ship.size in got["leader"]).size()
		check(hit == row[2] and got["pins"].size() == row[2], "%s at %s @%.2f: gun %d's leader reaches %d of %d mounts" % [row[0], BAYS[2], row[3], row[1], hit, row[2]])
	done.append("layouts")


## The first thing wrong with one layout, or "".
func _fault(guns: Array, pins: Dictionary, box: Rect2, ship: Rect2, k: float) -> String:
	var rows := Diagram.pin_layout(guns, pins, box, ship, k)
	if rows.size() != guns.size() or rows != Diagram.pin_layout(guns, pins, box, ship, k): return "not one steady row a gun"
	var title := Diagram.title_rect(box, k)
	for i in rows.size():
		var card: Rect2 = rows[i]["card"]
		var line: PackedVector2Array = rows[i]["leader"]
		var short: bool = rows[i]["short"]
		if rows[i]["slot"] != i or card.size != Vector2(Kit.px(296.0, k), Kit.px(52.0 if short else 112.0, k)): return "gun %d has the wrong card %s" % [i, card]
		if not box.encloses(card): return "card %d leaves the bay" % i
		if card.intersects(title): return "card %d meets the ship's name" % i
		if card.intersects(ship): return "card %d meets the ship" % i
		var arc := str(guns[i]["arc"])
		if (arc == "P" and card.end.y > ship.position.y) or (arc == "S" and card.position.y < ship.end.y): return "card %d is not on its own edge" % i
		if not arc in ["P", "S"] and card.get_center().x <= ship.get_center().x: return "card %d is not on the right" % i
		if not card.grow(0.5).has_point(line[0]): return "leader %d does not start on its card" % i
		if rows[i]["pins"].size() != (pins[i].size() if pins.has(i) else 1): return "gun %d lost a pin" % i
		for p: Vector2 in rows[i]["pins"]:
			if not ship.has_point(p): return "mount %s is off the picture" % p
			if not p in line: return "leader %d misses the mount at %s" % [i, p]
			if rows.any(func(o: Dictionary) -> bool: return o["card"].has_point(p)): return "mount %s is under a card" % p
		for part in _parts(line):
			if not box.encloses(part) or part.intersects(title): return "leader %d leaves the bay or meets the ship's name" % i
			for j in rows.size():
				if j == i: continue
				if part.intersects(rows[j]["card"]): return "leader %d runs under card %d" % [i, j]
				if _parts(rows[j]["leader"]).any(func(o: Rect2) -> bool: return part.intersects(o)): return "leaders %d and %d cross" % [i, j]
	for i in rows.size():
		for j in i:
			if rows[i]["card"].intersects(rows[j]["card"]): return "cards %d and %d meet" % [j, i]
	return ""


## Leaders run level or upright, so each part is a thin box, and two boxes that meet are a crossing or a touch.
func _parts(line: PackedVector2Array) -> Array:
	var out := []
	for i in line.size() - 1:
		out.append(Rect2(line[i], line[i + 1] - line[i]).abs().grow(0.4))
		if line[i].x != line[i + 1].x and line[i].y != line[i + 1].y: check(false, "a leader runs at a slant %s" % [line])
	return out


## No hull has two port guns today. Two stand full beside the name, and a third turns them all short.
func _check_many_guns() -> void:
	var box := Rect2(Vector2.ZERO, BAYS[0])
	var ship := Diagram.bay_ship(box.size, true, 1.0)
	for n in [2, 3]:
		for arc in ["P", "S"]:
			var guns := range(n).map(func(_i: int) -> Dictionary: return {"id": "battery", "arc": arc}) + [{"id": "lance", "arc": "F"}]
			var rows := Diagram.pin_layout(guns, {}, box, ship, 1.0)
			var fault := _fault(guns, {}, box, ship, 1.0)
			check(fault.is_empty(), "%d %s guns are clear (%s)" % [n, arc, fault])
			check(rows.slice(0, n).all(func(g: Dictionary) -> bool: return g["short"] == (n == 3)) and not rows[n]["short"], "%d %s guns: cards are %s" % [n, arc, "short" if n == 3 else "full"])
	check(Diagram.pin_layout([], {}, box, ship, 1.0).is_empty(), "no guns, no cards")
	done.append("many")


func _check_bay_off(ships: Dictionary) -> void:
	var same := 0
	var bay_ok := 0
	var spy := WordSpy.new()
	check(not spy.bay, "the bay is off until a screen turns it on")
	root.add_child(spy)
	for tpl: String in ships:
		var d := C.derive(ships[tpl])
		for size: Vector2 in BAYS + [Vector2(440, 250)]:
			for k: float in SCALES:
				spy.size = size
				spy.configure(C, ships[tpl], d, k)
				var off := spy.get_diagram_geometry()
				spy.bay = true
				var on := spy.get_diagram_geometry()
				spy.bay = false
				if _is_mains(off, spy, size, k) and spy.get_diagram_geometry() == off: same += 1
				var wide: Vector2 = on["ship_draw_size"]
				if absf(on["center"].x - size.x * 0.36) < 0.01 and wide.x <= minf(size.x * 0.66, Kit.px(760.0, k)) + 0.01 and is_equal_approx(wide.y * 2.0, wide.x) and wide.x > off["ship_draw_size"].x * 2.0: bay_ok += 1
	check(same == 52 * 16, "bay off: main's geometry for every hull and size (%d of %d)" % [same, 52 * 16])
	check(bay_ok == 52 * 16, "bay on: the ship is big and stands at 0.36 of the width (%d of %d)" % [bay_ok, 52 * 16])
	await process_frame
	await process_frame
	var words := spy.words
	spy.bay = true
	await process_frame
	await process_frame
	check(words > 0 and spy.words == words, "bay off draws the words, bay on does not (%d, then %d)" % [words, spy.words])
	spy.queue_free()
	done.append("off")


## The sums of _compute_layout and _compute_ship_box as they stand on main at 8788f6507c. Change them only with the bench's look.
func _is_mains(got: Dictionary, diagram: Diagram, size: Vector2, k: float) -> bool:
	var left := float(Kit.px(28.0, k))
	var wide := maxf(60.0, size.x - left - minf(size.x * 0.34, float(Kit.px(154.0, k))))
	var tall := maxf(60.0, size.y - float(Kit.px(12.0, k)) - float(Kit.px(14.0, k)))
	var reach := minf(tall * 0.49, wide * 0.49)
	var hexes := 2
	for w: Dictionary in diagram._weapons: hexes = maxi(hexes, int(w["max_range"]))
	var hex := reach / float(hexes)
	var ship := clampf(reach * (0.58 if diagram._is_two_hex else 0.54), float(Kit.px(54.0, k)), float(Kit.px(70.0, k)))
	for w: Dictionary in diagram._weapons:
		if w["all_round"]: ship = minf(ship, maxf(float(Kit.px(48.0, k)), float(w["max_range"]) * hex * 1.88))
	var rings: Array = got["rings"]
	return got.keys() == ["center", "max_hex", "px_per_hex", "key_ranges", "rings", "weapons", "overlaps", "ship_draw_size", "nominal_two_hex", "shield_ring_authored"] \
		and got["center"].is_equal_approx(Vector2(left + wide * 0.52, float(Kit.px(12.0, k)) + tall * 0.5)) and got["max_hex"] == hexes \
		and is_equal_approx(got["px_per_hex"], hex) and got["ship_draw_size"].is_equal_approx(Vector2(ship, ship * 0.5)) \
		and rings.size() == hexes and is_equal_approx(rings[-1]["radius_px"], reach) \
		and got["weapons"].all(func(w: Dictionary) -> bool: return is_equal_approx(w["radius_px"], float(w["max_range"]) * hex))


func _vecs(raw: Array) -> Array[Vector2]:
	var out: Array[Vector2] = []
	for p: Array in raw:
		out.append(Vector2(float(p[0]), float(p[1])))
	return out


func _same(got: Array, want: Array) -> bool:
	return got.size() == want.size() and range(want.size()).all(func(i: int) -> bool: return got[i].is_equal_approx(want[i]))


func check(ok: bool, what: String) -> void:
	if ok:
		print("  ok " + what)
	else:
		fails += 1
		printerr("FAIL " + what)
