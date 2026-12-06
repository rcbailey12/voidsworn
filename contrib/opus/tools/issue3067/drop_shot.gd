extends SceneTree
# Issue 3067: cloud frames of the real test battle at its home camera (placeholder hulls in the cloud), for a quick
# control-vs-branch look before the PC look_bench. Writes <out>_plan.png (the ship that is up, planning), <out>_rest.png
# (nothing selected or hovered) and <out>_hover.png (the pointer on one raised hull). Under cloud lavapipe the battle did
# not reach the player turn in 25 min (Dec 6); use it on a GPU, or grid_shot.gd for the grid alone.
# Run: VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1920x1080x24" godot --path godot
#   --rendering-driver vulkan --resolution 1920x1080 --script <abs path>/drop_shot.gd -- <out prefix>
const BattleScene = preload("res://scenes/battle/battle.tscn")
var b


func _init() -> void:
	_run.call_deferred()


func _idle() -> bool:
	return b.api != null and not b.warming and not b.busy and not b.thinking and b.batches.is_empty() and b.api.phase == "player"


func _free() -> void:
	for i in 900:
		if not b.thinking and not b._worker_owns_rules() and b._threat_tid < 0 and b._threat_current():
			return
		await process_frame


func _shot(path: String) -> void:
	for id in b.views:
		var sv = b.views[id]
		if is_instance_valid(sv) and sv.drop != null:
			sv._drop_step(1.0)
	for i in 8:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(path)
	print("[drop_shot] wrote ", path)


func _run() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "/tmp/drop3067"
	b = BattleScene.instantiate()
	b.tips_off = true
	root.add_child(b)
	var t0 := Time.get_ticks_msec()
	while not _idle() and Time.get_ticks_msec() - t0 < 900000:
		await process_frame
	await _free()
	b._refresh_ui()
	for i in 30:
		await process_frame
	b._on_hover(Vector2(4, 4))
	await _shot(out + "_plan.png")
	b.sel = ""
	b._refresh_ui()
	await _shot(out + "_rest.png")
	var raised := ""
	for id in b.views:
		var sv = b.views[id]
		if is_instance_valid(sv) and sv.drop != null and not sv.dead:
			var p: Vector2 = b.cam.unproject_position(sv.visual_position())
			if Rect2(Vector2(200, 200), root.get_visible_rect().size - Vector2(400, 400)).has_point(p):
				b._on_hover(p)
				if str(b._hover_uid) == str(id):
					raised = str(id)
					break
	print("[drop_shot] hovered ", raised)
	await _shot(out + "_hover.png")
	quit(0)
