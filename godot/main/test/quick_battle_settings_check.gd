extends SceneTree
# Issue 2984: Main's Quick Battle must apply Standard before rolling the fleet and start with Undo on.
# Run with -- --seed 1001 --fac hegemony --map open.
const GUARD := preload("res://tools/ci/check_guard.gd")
const MAIN := preload("res://main/main.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const API := preload("res://rules/battle_api.gd")

class TestMain extends MAIN:
	var simulate_player := false
	func player_launch() -> bool:
		return simulate_player

	func _ready() -> void:
		pass  # Skip startup and disk settings, but use the real Quick Battle entry point.

var failures := 0


func _init() -> void:
	GUARD.arm(self, "quick_battle_settings_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + message)
	if not ok:
		failures += 1


func _enemy_fleet(a: API) -> Array[String]:
	var ships: Array[String] = []
	for unit in a.view()["units"]:
		if unit["side"] == "enemy" and not unit["squadron"]:
			ships.append(str(unit["tpl"]))
	return ships


func _run() -> void:
	var main := TestMain.new()
	main.settings["ai"] = "standard"
	main.settings["sound"] = false
	main.settings.merge({"reduce_motion": true, "reduce_flashing": true, "shake": 0.5}, true)
	root.add_child(main)
	main.quick_battle()
	var battle := main.battle as BATTLE
	var actual: API = null
	if battle != null:
		actual = battle._deployment_api if battle._deployment_api != null else battle.api
	_check(actual != null, "Quick Battle built a battle through Main")
	if actual != null:
		var sc := battle.battle_cfg.duplicate(true)
		_check(int(sc["seed"]) == 1001 and sc["fac"] == "hegemony" and sc["map"] == "open",
			"the fixed Quick Battle is seeded (run with -- --seed 1001 --fac hegemony --map open)")
		var expected := {}
		for level in ["standard", "veteran"]:
			var reference := API.new()
			if reference.load_rules() != "":
				_check(false, "reference rules loaded")
				break
			reference.interactive_deployment = true
			sc["ai"] = level
			reference.new_battle_scenario(sc)
			expected[level] = _enemy_fleet(reference)
		var fleet := _enemy_fleet(actual)
		var standard: Array = expected.get("standard", [])
		var veteran: Array = expected.get("veteran", [])
		_check(not standard.is_empty() and not veteran.is_empty() and standard != veteran,
			"the seed gives different Standard and Veteran fleets")
		_check(fleet == standard, "Quick Battle built the Standard fleet (got %s, expected %s)" % [fleet, standard])
		_check(actual.R.UNDO_ON, "Quick Battle has Undo enabled")
		_check(battle.reduce_motion and battle.reduce_flashing and battle.gfx.reduce_motion
			and battle.gfx.reduce_flashing and battle.gfx.shake_scale == 0.5, "Quick Battle starts with both comfort options and reduced shake")
		battle._toggle_opt("motion")
		_check(not battle.reduce_motion and not battle.gfx.reduce_motion and battle.gfx.reduce_flashing
			and not battle.hud.comms_still and battle.views.values().all(func(v): return not v.calm), "live motion toggle leaves flashing reduced")
		battle._toggle_opt("flash")
		_check(not battle.reduce_flashing and not battle.gfx.reduce_flashing and battle.gfx.shake_scale == 0.5,
			"live flashing toggle keeps the shake setting")
		# Exercise save_settings and _apply_display even on the headless renderer.
		main.simulate_player = true
		for mode in BATTLE.FSR2_AA:
			main.settings.battle_aa = mode
			main.settings.render_scale = 0.85
			root.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
			root.scaling_3d_scale = BATTLE.FSR2_AA[mode]
			for option in ["sound", "motion", "flash", "uiscale", "shake"]:
				battle._toggle_opt(option)
				_check(root.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2 and
					is_equal_approx(root.scaling_3d_scale, BATTLE.FSR2_AA[mode]), mode + " survives " + option)
		main.battle = null
		main._apply_display()
		_check(root.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR and is_equal_approx(root.scaling_3d_scale, 0.85),
			"outside battle the player's ordinary scale applies again")
	main.queue_free()
	await process_frame
	quit(1 if failures else 0)
