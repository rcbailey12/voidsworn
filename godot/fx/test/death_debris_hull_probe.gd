extends "res://fx/test/death_debris_hull_check.gd"
## Issue 3064 done-when probe: death_debris_hull_check.gd on the built slice ships, V16_37 (Sunward Vigil) and I15_11
## (Glasswright Prism), loaded from the installed A4 scenes like bench/arrival_damage_probe.gd. Every Jolt debris body
## their deaths throw (with the layered effects on and off, plus the late fallback shard) must wear that ship's own hull
## maps and its faction's interior roles: "generic=0". Run on the PC (needs the built ship files):
## godot --headless --path godot --script res://fx/test/death_debris_hull_probe.gd [-- <installed godot/gen folder>]

const SV := preload("res://render/ship_view.gd")
const SLICE := [["V16_37", "sunward", "Cruiser"], ["I15_11", "glasswrights", "Cruiser"]]


func guard_name() -> String:
	return "death_debris_hull_probe"


func rows() -> Array:
	return SLICE


func plan() -> Array:
	var cases := []
	for mode in ["all", ""]:
		for row in rows():
			cases.append([row, mode, "high"])
	return cases


func fixture_stage() -> bool:
	return false


func prepare() -> bool:
	var args := OS.get_cmdline_user_args()
	var gen := str(args[0]).replace("\\", "/") if not args.is_empty() else "res://gen"
	SV.manifest_path = gen.path_join("manifest.json")
	var ships: Dictionary = SV.manifest().get("ships", {})
	for row in SLICE:
		var path := gen.path_join("ships/%s.scn" % row[0])
		if not ships.has(row[0]) or not ResourceLoader.exists(path, "PackedScene"):
			printerr("DEATH_DEBRIS_HULL missing A4 scene: ", path)
			return false
		ships[row[0]]["res"] = path
	print("DEATH_DEBRIS_HULL source=", gen)
	return true


func make_ship(fx, world: Node3D, row: Array) -> Variant:
	var sv := SV.new()
	world.add_child(sv)
	sv.setup({"id": row[0], "code": row[0], "fac": row[1], "cls": row[2], "facing": 0,
		"hp": 100, "maxHp": 100, "size": 1.0}, Vector3.ZERO, true)
	sv.set_process(false)
	if not sv.a4:
		return null
	fx.defer_initial_cuts = false
	fx.add_ship(row[0], sv, {"faction": row[1], "cls": row[2], "code": row[0], "size": 1.0, "shielded": false})
	return fx.ship(row[0])
