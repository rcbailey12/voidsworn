extends SceneTree
# Issue 2419 step 1 (Artoo on PR 2480): the combat fixture's verdict (bench/scene_gate.gd flash_verdict) fails an all-layers
# run that saw no core picture, a core over its caps, an effect flash count over 3 a second or failed screen counters, and
# marks the core gate "n/a" with the core layer off.
#   godot --headless --path godot -s res://bench/test/flash_verdict_check.gd
const SG := preload("res://bench/scene_gate.gd")

var fails := 0


func check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		fails += 1


func _init() -> void:
	var good := {"pictures": 6, "max_lifetime_s": 0.66, "max_heat_hold_s": 0.2}
	var v: Dictionary = SG.flash_verdict(true, 3, true, {"pictures": 0, "max_lifetime_s": 0.0, "max_heat_hold_s": 0.0})
	check(not v["pass"] and str(v["core"]).begins_with("FAIL"), "all layers, no core picture seen: FAIL (%s)" % str(v))
	v = SG.flash_verdict(true, 3, true, good)
	check(v["pass"] and v["core"] == "PASS", "all layers, cores inside the caps: PASS (%s)" % str(v))
	v = SG.flash_verdict(true, 3, true, {"pictures": 6, "max_lifetime_s": 0.8, "max_heat_hold_s": 0.2})
	check(not v["pass"], "a core living 0.8 s: FAIL (%s)" % str(v))
	v = SG.flash_verdict(true, 3, true, {"pictures": 6, "max_lifetime_s": 0.66, "max_heat_hold_s": 0.3})
	check(not v["pass"], "full heat held 0.3 s: FAIL (%s)" % str(v))
	v = SG.flash_verdict(true, 4, true, good)
	check(not v["pass"] and not v["effect_ok"], "4 effect flashes in a second: FAIL (%s)" % str(v))
	v = SG.flash_verdict(false, 2, true, good)
	check(not v["pass"], "screen counters failed: FAIL (%s)" % str(v))
	v = SG.flash_verdict(true, 2, false, {"pictures": 0, "max_lifetime_s": 0.0, "max_heat_hold_s": 0.0})
	check(v["pass"] and v["core"] == "n/a", "core layer off: core n/a, PASS (%s)" % str(v))
	print("FLASH_VERDICT failures=%d" % fails)
	quit(1 if fails > 0 else 0)
