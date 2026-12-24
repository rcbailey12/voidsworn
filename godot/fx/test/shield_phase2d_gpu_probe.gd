extends "res://fx/test/shield_phase2d_check.gd"
## Issue 4466 (audit bug R2): the drawn half of shield_phase2d_check.gd section 6. GitHub runs that check headless, where
## _cells_drawn returns at once, so its pixel comparisons ran nowhere. This runs them on a real renderer, with no ship files:
## godot --path godot --script res://fx/test/shield_phase2d_gpu_probe.gd


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		_check(false, "the drawn shield cells need a real renderer: run without --headless")   # never a silent pass
	else:
		var world := Node3D.new()
		root.add_child(world)
		await _cells_drawn(world, _cells_baked())
		world.queue_free()
		await process_frame
	print("shield_phase2d_gpu_probe: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)
