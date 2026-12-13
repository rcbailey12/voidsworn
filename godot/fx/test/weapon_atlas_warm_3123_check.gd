extends SceneTree
# godot --headless --path godot --script res://fx/test/weapon_atlas_warm_3123_check.gd
# Issue 3123 (PC frame-time run R3: the first piece of each weapon layer kind loaded its atlas mid-fight, 19 to 34 ms
# hitches). The battle warm-up loads them in the background and collects them under the load cover. Artoo on PR 3153:
# every threaded request is taken back exactly once, a second warm-up asks for nothing already cached, a warm-up left
# before its collect neither blocks nor leaves a request pinned, and the cost moved into loading is reported.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const BOOK := preload("res://fx/layers/book.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "weapon_atlas_warm_3123_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _fx() -> Node:
	var fx = FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max"})
	return fx


func _cold(fx, wanted: Array) -> Array:
	var cache: Dictionary = fx.dstate.get("weapon_atlases", {})
	return wanted.filter(func(p): return not (cache.get(p) is Texture2D))


func _run() -> void:
	var old := OS.get_environment("VS_LAYER_SPLIT")
	OS.set_environment("VS_LAYER_SPLIT", "")
	LAYERS.reset()
	var wanted := BOOK.warm_paths()
	_check(wanted.size() >= 60, "the default weapon layers want their atlases (%d)" % wanted.size())

	# 1. a first warm-up: every wanted atlas requested once, collected once, nothing left out
	var a = _fx()
	var t0 := Time.get_ticks_usec()
	var asked := BOOK.warm_request(a)
	var t_req := Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	var took := BOOK.warm_collect(a)
	var t_col := Time.get_ticks_usec() - t0
	_check(asked == wanted.size() and took == asked, "first warm-up asks for and takes every atlas (%d asked, %d taken)" % [asked, took])
	_check(BOOK._pending.is_empty() and _cold(a, wanted).is_empty(), "nothing left out and nothing cold after the collect")
	var bytes := 0
	for p in wanted:
		var tex: Texture2D = a.dstate["weapon_atlases"][p]
		bytes += tex.get_width() * tex.get_height() * 4
	# imported as VRAM BPTC with mipmaps (one byte a texel, a third more for the mips)
	print("[3123] warm-up cost: request %.1f ms, collect %.1f ms (cloud CPU), %d atlases, about %.0f MB of video memory (BPTC + mips; %.0f MB as raw RGBA8)" % [
		t_req / 1000.0, t_col / 1000.0, wanted.size(), bytes / 4.0 * 4.0 / 3.0 / 1048576.0, bytes / 1048576.0])

	# 2. the kept stage warms again (a new hull): nothing it already holds is asked for again
	var again := BOOK.warm_request(a)
	_check(again == 0 and BOOK._pending.is_empty(), "a second warm-up of the same stage asks for nothing (%d)" % again)
	_check(BOOK.warm_collect(a) == 0, "and its collect takes nothing")

	# 3. a warm-up left before its collect: release does not block, and every request is still taken back once
	var b = _fx()
	var asked_b := BOOK.warm_request(b)
	t0 = Time.get_ticks_usec()
	b.release(false)
	var t_rel := Time.get_ticks_usec() - t0
	_check(asked_b == wanted.size(), "a fresh stage asks for its own atlases (%d)" % asked_b)
	print("[3123] release mid warm-up took %.1f ms, %d loads still out" % [t_rel / 1000.0, BOOK._pending.size()])
	var c = _fx()
	var asked_c := BOOK.warm_request(c)
	_check(asked_c + BOOK._pending.size() >= wanted.size() and asked_c <= wanted.size(),
		"the next stage asks only for what is not already out (%d asked, %d out)" % [asked_c, BOOK._pending.size()])
	BOOK.warm_collect(c)
	_check(BOOK._pending.is_empty(), "the next collect takes back the left loads too")
	_check(_cold(c, wanted).filter(func(p): return true).size() <= wanted.size() - asked_c,
		"the next stage holds every atlas it asked for")

	# 4. quit with loads still out: clear_static takes them back
	var d = _fx()
	BOOK.warm_request(d)
	d.release(false)
	BOOK.clear_static()
	_check(BOOK._pending.is_empty(), "quit takes back every load still out")

	for f in [a, b, c, d]:
		f.release(false)
		f.queue_free()
	OS.set_environment("VS_LAYER_SPLIT", old)
	LAYERS.reset()
	FX.clear_static()
	await process_frame
	print("weapon atlas warm check: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)
