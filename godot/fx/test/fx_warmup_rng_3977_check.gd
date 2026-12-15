extends SceneTree
# godot --headless --path godot --script res://fx/test/fx_warmup_rng_3977_check.gd
# Issue 3977 (Moonshot Lane 1): the effect warm-up drew from fx.rng (spr(at + rdir()), and every emitter's per-particle
# seed), so a kept battle stage that skips the warm-up (issue 3055, every hull drawn before) started the battle's
# cosmetic random stream at a different point than a full warm-up did. The warm-up now leaves fx.rng exactly as it
# found it: a warmed fx and a skipped one draw the same next numbers.
# Headless runs the one-go warm-up (warmup_batch 0): the sliced load (battle.gd sets 2) waits on
# RenderingServer.frame_post_draw, which the headless dummy renderer never sends. Its restores sit before each await in
# the same runs of draws, which part 2 holds in the source.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SEED := 3977
var failures := 0
var _fxs: Array = []


func _init() -> void:
	GUARD.arm(self, "fx_warmup_rng_3977_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _fx(world: Node3D, cam: Camera3D) -> Node:
	var fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "max", "seed": SEED, "camera": cam})
	fx.warmup_batch = 0
	_fxs.append(fx)
	return fx


func _draws(fx) -> Array:
	return [fx.rdir(), fx.rng.randf(), fx.rng.randi()]


func _warmup_source() -> String:
	var src := FileAccess.get_file_as_string("res://fx/fx.gd")
	var a := src.find("\nfunc warmup(")
	var b := src.find("\nfunc ", a + 1)
	return src.substr(a, b - a) if a >= 0 and b > a else ""


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.current = true

	# 1. the skip path (a kept stage that does not warm, battle.gd stage_warm_skipped) against a full warm-up
	var skipped = _fx(world, cam)
	var start: int = skipped.rng.state
	var want := _draws(skipped)
	var warmed = _fx(world, cam)
	_check(warmed.rng.state == start, "setup with the same seed starts at the same state")
	await warmed.warmup(cam, 0)
	_check(warmed.warmed == true, "the warm-up ran to its end (fx.warmed, not an early return)")
	_check(warmed.rng.state == start, "the warm-up leaves fx.rng.state untouched (%d, want %d)" % [warmed.rng.state, start])
	_check(_draws(warmed) == want, "a warmed fx draws the same next numbers as a skipped one")

	# 2. the source: no rdir() in the warm-up, and the first run of warm draws restores the state before its first
	# sliced-load await (so another system's draws between frames are never undone)
	var body := _warmup_source()
	_check(body != "", "fx.gd still has func warmup")
	_check(not body.contains("rdir()"), "the warm-up never calls rdir()")
	var keep := body.find("var rng_keep: int = rng.state")
	var restore := body.find("rng.state = rng_keep", keep)
	var first_draw := body.find("spr(", keep)
	var next_await := body.find("await ", keep)
	_check(keep >= 0 and first_draw > keep and restore > first_draw and next_await > restore,
		"the warm draws sit between the state snapshot and its restore, before the next await")

	for f in _fxs:
		f.release(false)
		f.queue_free()
	world.queue_free()
	FX.clear_static()
	await process_frame
	print("fx warmup rng check: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)
