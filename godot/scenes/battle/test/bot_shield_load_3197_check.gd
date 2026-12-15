extends SceneTree
# Issue 3197: the export's bot run "hung" in battle 9 at seed 1000. It was no deadlock: a headless bot battle builds every
# ship in one main-thread call, and each uncached fitted shield skin was baked inside that call (1.5 s a hull in the
# cloud, 26 to 37 s for the placeholder Glasswright hulls, longer on a busy PC). The game froze for that long, the battle's
# 60 s softlock watch fired in the load, and the 600 s run guard cut the campaign. Now a bot battle bakes the skin on a
# worker (fx.async_shield_skins) and installs it from fx.step, as the sliced player load does.
# This check plays the same cold load twice on rules scenario s1 with the skin cache off:
#   - as a plain headless battle (the old synchronous path): the skin bake shows in the main thread's add:shield time;
#   - as a bot battle: add:shield stays under a quarter of that, the bake runs on a worker, and every shielded ship
#     still gets its fitted skin within 60 s of frames.
# Run: godot --headless --path godot --script res://scenes/battle/test/bot_shield_load_3197_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const CACHE := preload("res://fx/fx_shield_cache.gd")

var failures := 0


func _init() -> void:
	GUARD.arm(self, "bot_shield_load_3197_check", 300.0)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)
	else:
		print("ok: ", message)


# One cold load. Returns [main-thread add:shield ms, the battle node] or [] when the scenario does not load.
func _load(bot: bool) -> Array:
	SHIP._shield_skin_arrays.clear()
	SHIP._session_shield_keys.clear()
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		_check(false, error)
		return []
	api.new_battle_scenario("s1", 3197)
	api.R.B["terrain"].clear()
	var b := BATTLE.new()
	# With all ships on one plane, _ready's default fleet can warm the same shield
	# keys before timing starts. Load only the cold scenario under test.
	b.external = true
	b.bot = bot
	b.cine = "off"
	b.follow = false
	root.add_child(b)
	var prof0 := int((b.gfx.prof as Dictionary).get("add:shield", 0)) if b.gfx != null else 0
	await b._begin(api)
	var ms := (int((b.gfx.prof as Dictionary).get("add:shield", 0)) - prof0) / 1000.0 if b.gfx != null else -1.0
	return [ms, b]


func _shielded(fx) -> Array:
	var out: Array = []
	for id in fx.ships:
		var s = fx.ships[id]
		if s.shielded and s._shield_mi != null:
			out.append(s)
	return out


func _run() -> void:
	OS.set_environment("VS_SHIELD_SHAPE", "fitted")
	CACHE.off = true
	var sync := await _load(false)
	if sync.is_empty():
		quit(1)
		return
	var sync_ms: float = sync[0]
	var b0 = sync[1]
	_check(b0.gfx != null, "the G4 effects are in the build")
	if b0.gfx == null:
		quit(1)
		return
	_check(not b0.gfx.async_shield_skins, "a plain headless battle keeps the synchronous skin bake")
	var ships0 := _shielded(b0.gfx)
	_check(not ships0.is_empty(), "scenario s1 has shielded ships")
	_check(sync_ms >= 200.0, "the cold synchronous load bakes on the main thread (add:shield %.0f ms; the comparison below needs a real bake)" % sync_ms)
	b0.queue_free()
	await process_frame
	await process_frame

	var bot := await _load(true)
	if bot.is_empty():
		quit(1)
		return
	var bot_ms: float = bot[0]
	var b1 = bot[1]
	var fx = b1.gfx
	_check(fx.async_shield_skins, "a bot battle bakes shield skins on a worker")
	_check(bot_ms < sync_ms * 0.25, "the bot battle's load spends %.0f ms of main thread on shields, under a quarter of the old %.0f ms" % [bot_ms, sync_ms])
	var ships1 := _shielded(fx)
	_check(ships1.size() == ships0.size(), "the bot battle builds a shield for every shielded ship (%d of %d)" % [ships1.size(), ships0.size()])
	var t0 := Time.get_ticks_msec()
	var waiting := ships1.size()
	while waiting > 0 and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
		waiting = 0
		for s in ships1:
			if s._shield_tm == null:
				waiting += 1
	_check(waiting == 0, "every bot ship's fitted skin installs from the worker (%d still on the egg after %d ms)" % [waiting, Time.get_ticks_msec() - t0])
	for s in ships1:
		if s._shield_tm != null:
			_check(bool(s._shield_mat.get_shader_parameter("fitted_shape")), "%s draws the fitted shape once its skin is in" % s.id)
	b1.queue_free()
	CACHE.off = false
	await process_frame
	print("bot_shield_load_3197_check: %s (sync add:shield %.0f ms, bot %.0f ms)" % ["PASS" if failures == 0 else "FAIL", sync_ms, bot_ms])
	quit(0 if failures == 0 else 1)
