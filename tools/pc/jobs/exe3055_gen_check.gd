extends SceneTree
# Issue 3055 (PC seat, Board #213 Dec 8): run after build_assets --ships-only on the exe checkout. Proves the ship cache
# prune, not only the "ships refreshed" line (Artoo): the 36 damage and wreck scenes EXE3055R5B packed with missing
# textures are each gone or complete, and no resource under res://gen has a missing dependency. OPUS3055_EXE.bat copies
# this file into the checkout's godot folder, runs it headless and removes it. Exit 1 on any failure.
const R5B_HULLS := ["V1b_r_23", "V16_37", "V15_37", "V14_23", "O3_11", "O2_37", "I8_37", "I16_11", "I15_11", "I14_23",
	"I11_37", "H4_11", "H10_23", "B22_11", "B21_11", "B20_11", "B19_11", "B16_23"]
var n := 0
var bad := 0


func _gone(p: String) -> Array:
	var out: Array = []
	for d in ResourceLoader.get_dependencies(p):
		var dep := ""
		for q in str(d).split("::"):
			if q.begins_with("res://"):
				dep = q
		if dep == "":
			continue
		if FileAccess.file_exists(dep + ".import") and not FileAccess.file_exists(dep):
			out.append(dep + " (only its .import)")
		elif not FileAccess.file_exists(dep) and not ResourceLoader.exists(dep):
			out.append(dep)
	return out


func _walk(dir: String) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".scn") or f.ends_with(".tscn") or f.ends_with(".res") or f.ends_with(".tres"):
			var p := dir.path_join(f)
			n += 1
			var g := _gone(p)
			if not g.is_empty():
				bad += 1
				print("[gencheck] MISSING %s %s" % [p, JSON.stringify(g)])
	for d in DirAccess.get_directories_at(dir):
		_walk(dir.path_join(d))


func _init() -> void:
	var kept := 0
	for code in R5B_HULLS:
		for kind in ["damage", "wreck"]:
			if FileAccess.file_exists("res://gen/%s/%s_%s.scn" % [kind, code, kind]):
				kept += 1
	_walk("res://gen")
	var ok := n > 0 and bad == 0
	print("[gencheck] %s: %d gen resources, %d with a missing dependency; of the 36 R5B scenes %d still present (each checked above)" % ["OK" if ok else "FAIL", n, bad, kept])
	quit(0 if ok else 1)
