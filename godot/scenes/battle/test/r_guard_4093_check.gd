# Issue 4093 (Tech Debt Wave 3A): the _R() worker-lock audit. battle.gd reads the rules object (api.R, which the API's
# lock does not cover) only through _R(). In a debug build _R() counts every read and reports one made while a worker
# task of the battle owns the rules: the enemy's step or the bot's command (the think task), the threat map, or a step
# handed off when the battle left. This plays the shared bot battle (tools/ci/bot_battle.gd: a real campaign start, then
# the real battle scene with both sides on the game's AI, so every enemy step and bot command runs on the worker while
# the main thread draws) and fails unless the rules were read through the guard and never while a worker owned them.
#   godot --headless --path godot --script res://scenes/battle/test/r_guard_4093_check.gd
extends "res://tools/ci/bot_battle.gd"

const Battle := preload("res://scenes/battle/battle.gd")


func _pass() -> void:
	if ended:
		return
	var audit: Dictionary = Battle.r_audit
	print("r_guard 4093: %d api.R reads checked, %d made while a worker owned the rules%s" % [int(audit["checked"]), int(audit["violations"]),
		(" (first: %s)" % audit["first"]) if int(audit["violations"]) > 0 else ""])
	if not OS.is_debug_build():
		_fail("the _R() audit runs only in a debug build")
		return
	if int(audit["checked"]) <= 0:
		_fail("the battle never read the rules through _R()")
		return
	if int(audit["violations"]) > 0:
		_fail("%d api.R read(s) while a worker owned the rules, first while %s" % [int(audit["violations"]), audit["first"]])
		return
	super._pass()
