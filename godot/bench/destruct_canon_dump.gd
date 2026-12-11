extends SceneTree
## Refs #3080. Writes the canonical geometry of a wound rebuild and a death cut (bench/destruct_canon.gd) to a JSON file,
## so two commits, or the stand-in off and on, can be compared triangle for triangle. Runs on a commit without the
## stand-in too (the PC job copies this file and destruct_canon.gd onto the control side).
##   synthetic:  godot --headless --path godot --script res://bench/destruct_canon_dump.gd -- <out.json> synthetic [segs] [plates]
##   installed:  godot --headless --path godot --script res://bench/destruct_canon_dump.gd -- <out.json> <godot/gen> I15_11 V16_37
## VS_DESTRUCT_PROXY=0 turns the stand-in off on a commit that has it.

const GUARD := preload("res://tools/ci/check_guard.gd")
# loaded from beside this script, so the PC job can run it from its out folder on a commit without it
var CANON: GDScript


func _init() -> void:
	CANON = load((get_script() as Script).resource_path.replace("\\", "/").get_base_dir().path_join("destruct_canon.gd"))
	GUARD.arm(self, "destruct_canon_dump", 2300.0)
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("CANON usage: -- <out.json> synthetic [segs] [plates] | <gen> <code>...")
		quit(2)
		return
	var out_path := str(args[0])
	var world := Node3D.new()
	root.add_child(world)
	var out := {}
	if str(args[1]) == "synthetic":
		var segs := int(args[2]) if args.size() > 2 else 1024
		var plates := args.size() > 3 and str(args[3]) == "1"
		var made: Array = CANON.synthetic_ship(world, segs, plates, true)
		out["synthetic_%d%s" % [segs, "_plates" if plates else ""]] = await _one(made)
	else:
		var gen := str(args[1]).replace("\\", "/")
		var codes: Array = args.slice(2) if args.size() > 2 else ["I15_11", "V16_37"]
		for code in codes:
			var made: Array = CANON.real_ship(world, gen, code)
			if made.is_empty():
				quit(1)
				return
			out[code] = await _one(made)
	if out.values().has({}):
		printerr("CANON missing wound or death geometry")
		quit(1)
		return
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f == null:
		printerr("CANON cannot write ", out_path)
		quit(1)
		return
	f.store_string(JSON.stringify(out, " ", true))
	f.close()
	print("CANON wrote ", out_path)
	print("CANON PASS")
	quit()


func _one(made: Array) -> Dictionary:
	var fx = made[0]
	var s = made[1]
	var L: float = s.hull.L
	var ents: Array = CANON.ents(fx, s)
	var t0 := Time.get_ticks_usec()
	var res: Dictionary = await CANON.rebuild(self, fx, s, ents)
	var wound_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var t1 := Time.get_ticks_usec()
	var wound: Dictionary = CANON.wound_canon(res, L)
	var canon_ms := (Time.get_ticks_usec() - t1) / 1000.0
	t0 = Time.get_ticks_usec()
	var pieces: Array = await CANON.death_pieces(self, fx, s)
	if wound.is_empty() or pieces.is_empty():
		return {}
	var death_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var death: Dictionary = CANON.death_canon(pieces, L)
	var env := OS.get_environment("VS_DESTRUCT_PROXY")
	print("CANON hull tris=%d marks=%d wound=%.0f ms death=%.0f ms canon=%.0f ms pieces=%d stand-in env=%s" % [s.hull.tri_count,
		ents.size(), wound_ms, death_ms, canon_ms, pieces.size(), env if env != "" else "default"])
	return {"tris": s.hull.tri_count, "marks": ents.size(), "wound_ms": wound_ms, "death_ms": death_ms, "wound": wound, "death": death}
