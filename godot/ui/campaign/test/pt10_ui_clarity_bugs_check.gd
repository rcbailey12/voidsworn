extends SceneTree
## Playtest 10. Inspect the actual controls and painted warning, including an empty firing lane.
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const Watch := preload("res://ui/battle/threat_watch.gd")
const Pill := preload("res://ui/battle/threat_pill.gd")
var failed := 0

func _init() -> void:
	preload("res://tools/ci/check_guard.gd").arm(self, "pt10_ui_clarity_bugs_check")
	_run.call_deferred()

func check(ok: bool, what: String) -> void:
	if not ok: failed += 1
	print(("PASS " if ok else "FAIL ") + what)

func _warning() -> void:
	var kit := preload("res://tools/ci/fuzz_kit.gd").new("pt10", "res://ui/campaign/test/pt10_ui_clarity_bugs_check.gd")
	check(kit.load_rules() == "", "load battle rules")
	kit.deal({"seed": 4859, "kind": "boss", "fac": "sunward", "enemies": ["ascendant"], "admiral": "vex", "fleet": ["harrow"]})
	var boss: Dictionary = kit.boss()
	var R = kit.R
	kit.put(boss, 14, 8, 3)
	kit.put(kit.P[0], 1, 8, 0)
	R.B.cmdENext = null
	R.B.round = 3
	check(R._nova_hits(boss, R.alive("player")).is_empty(), "note_028 fleet beyond the blast")
	var pill := Pill.new()
	for cd in [0, 2]:
		boss.abCd = cd
		if cd: R.bossCmdTick()
		pill.info = Watch.read(R, "", true)
		pill.fit(1.0, 960)
		var lines := PackedStringArray()
		for part in pill.spec.segments:
			for line in part.lines: lines.append(line.text)
		var words := " ".join(lines)
		if cd:
			check("SUNWARD WRATH" in words and "1 ROUND" in words and "SPINAL CANNON" in words and "2 ROUNDS" in words, "note_030 simultaneous clocks")
		else:
			check("CAN FIRE ON ACTIVATION" in words and "3-9" in words and "READY NOW" not in words, "note_028 conditional cannon and range")
	pill.free()
	kit.close()

func _run() -> void:
	_warning()
	root.size = Vector2i(2560, 1440)
	root.content_scale_size = Vector2i.ZERO
	var C := Campaign.new()
	check(C.load_tables() == "", "load campaign rules")
	C.fixed_clock = true
	C.seed_rng(4859)
	C.newRun("vex", "sunward")
	C.modal_d = null
	C.shipyardScreen({"id": "SY-4859", "type": "shipyard", "stock": {"hulls": ["warden"], "cap": [], "mods": ["prow"], "sold": []}})
	var ui := UI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	ui.map3d.intel = preload("res://ui/campaign/map_intel.gd").new(C)
	for i in 5: await process_frame
	var yard: Yard = ui.page_box.get_child(0)
	var pin: Control = yard._plan_rows[0]
	pin.grab_focus()
	check(yard._hover_card.visible and yard._hover_card_rect().encloses(pin.get_global_rect()) and pin.self_modulate.a == 0, "note_007 one expanded weapon at its mount")
	yard._preview("mark", "upgradeMk", yard.selected.uid, -1, "Upgrade")
	check(not yard._hover_card.visible and pin.self_modulate.a == 1, "preview restores the pin")
	C.mapScreen()
	for size in [Vector2i(2560, 1440), Vector2i(1024, 768)]:
		root.size = size
		for i in 5: await process_frame
		var key: Button = ui.page_box.find_child("MapKey", true, false)
		var legend := ui.page_box.find_child("StopLegend", true, false) as Control
		var expanded := is_instance_valid(legend) and legend.is_visible_in_tree()
		check(key.is_visible_in_tree() and (expanded and key.is_ancestor_of(legend) if size.x > 1024 else not expanded), "note_022 one Map Key at %s" % size)
		for code in [KEY_ENTER, KEY_SPACE]:
			key.grab_focus()
			for down in [true, false]:
				var event := InputEventKey.new()
				event.keycode = code
				event.pressed = down
				root.push_input(event)
			await process_frame
			check(ui._overlay == "key", "focused Map Key opens with " + OS.get_keycode_string(code))
			ui._rows[0].btn.pressed.emit()
			check(ui._overlay == "", "route closes the key")
			for i in 3: await process_frame
	ui.free()
	preload("res://render/static_caches.gd").clear_all()
	quit(int(failed > 0))
