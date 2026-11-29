extends SceneTree
# R466: these shipped assets used to disappear from CI through temporary .gdignore files.
const GUARD := preload("res://tools/ci/check_guard.gd")


func _initialize() -> void:
	GUARD.arm(self, "runtime_imports_check")
	_run.call_deferred()


func _run() -> void:
	var errors := 0
	for path in ["res://audio/clips/boomBig_0.ogg", "res://music/tracks/boss_final.ogg", "res://portraits/painted/aelith.webp"]:
		var resource := ResourceLoader.load(path) if ResourceLoader.exists(path) else null
		var valid := resource is AudioStreamOggVorbis if path.ends_with(".ogg") else resource is Texture2D
		if not valid:
			printerr("FAIL: runtime asset did not import and load: ", path)
			errors += 1
	if errors == 0: print("PASS: shipped sound, music and painted portrait load as Godot resources")
	quit(1 if errors else 0)
