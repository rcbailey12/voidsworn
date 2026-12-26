extends SceneTree

const Guard := preload("res://tools/ci/check_guard.gd")
const Walkers := preload("res://tools/ci/ui_craft_walkers.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const Orders := preload("res://ui/theme/orders_kit.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")

var failures := 0


func _initialize() -> void:
	Guard.arm(self, "ui_craft_walkers_test")
	_run.call_deferred()


func _run() -> void:
	_pills()
	_primaries()
	print("ui_craft_walkers_test: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


func _expect(tree: Node, walker: Callable, expected := "") -> void:
	var issues: Array[String] = []
	walker.call(tree, issues)
	if issues.size() != int(not expected.is_empty()) or (not issues.is_empty() and not issues[0].contains(expected)):
		printerr("FAIL %s expected '%s', got %s" % [tree.name, expected, issues])
		failures += 1


func _pills() -> void:
	var walk := Walkers.check_pills
	var screen := VBoxContainer.new()
	var row := HBoxContainer.new()
	screen.add_child(row)
	var pill := Kit.stat_pill("5", "All ships in range", &"neutral")
	row.add_child(pill)
	row.add_child(Kit.icon_chip("coins", "4", "credits", &"money"))
	row.add_child(Kit.stat_pill("20"))
	_expect(screen, walk)
	var fourth := Kit.stat_pill("1")
	row.add_child(fourth)
	_expect(screen, walk, "three pills")
	fourth.hide()
	_expect(screen, walk)
	fourth.show()
	fourth.reparent(pill.get_child(0))
	_expect(screen, walk, "inside a pill")
	fourth.free()
	for tone in [&"act", &"ember"]:
		pill.set_meta("t3_pill_tone", tone)
		_expect(screen, walk, "ember")
	pill.set_meta("t3_pill_tone", &"shield")
	for state in ["pressed", "hover", "hover_pressed"]:
		pill.add_theme_stylebox_override(state, StyleBoxFlat.new())
		_expect(screen, walk, state)
		pill.remove_theme_stylebox_override(state)
	var caption := pill.find_child("PillCaption", true, false) as Label
	for text in [" ", "All five ships in range", "One ship.  ", "One two\tthree four\nfive"]:
		caption.text = text
		_expect(screen, walk, "PillCaption")
	caption.text = "One  ship"
	_expect(screen, walk)
	# A rebuild leaves the previous row's children in the tree until the frame ends.
	caption.text = "Retired."
	pill.add_theme_stylebox_override("hover", StyleBoxFlat.new())
	for old in row.get_children():
		old.queue_free()
	for i in 3:
		row.add_child(Kit.stat_pill(str(i)))
	_expect(screen, walk)
	var extra := Kit.stat_pill("4")
	row.add_child(extra)
	_expect(screen, walk, "three pills")
	extra.free()
	var grid := GridContainer.new()
	grid.columns = 3
	screen.add_child(grid)
	for i in 6:
		grid.add_child(Kit.stat_pill(str(i)))
	_expect(screen, walk)
	grid.columns = 4
	_expect(screen, walk, "three pills")
	grid.free()
	var flow := HFlowContainer.new()
	screen.add_child(flow)
	for i in 4:
		flow.add_child(Kit.stat_pill(str(i)))
	_expect(screen, walk, "three pills")
	flow.get_child(3).position.y = 50
	_expect(screen, walk)
	flow.free()
	for i in 4:
		screen.add_child(Kit.stat_pill(str(i)))
	_expect(screen, walk)
	screen.free()


func _primary(parent: Node) -> Button:
	var button := Button.new()
	parent.add_child(button)
	Orders.wire_sound(button, "primary")
	return button


func _primaries() -> void:
	var walk := Walkers.check_one_primary
	var screen := Control.new()
	screen.name = "Screen"
	root.add_child(screen)
	_expect(screen, walk)
	_primary(screen)
	var panel := Panel.new()
	screen.add_child(panel)
	var other := _primary(panel)
	_expect(screen, walk, "Screen: multiple")
	other.disabled = true
	_expect(screen, walk)
	other.disabled = false
	panel.hide()
	_expect(screen, walk)
	panel.show()
	other.hide()
	_expect(screen, walk)
	other.show()
	Orders.wire_sound(other, "quiet")
	_expect(screen, walk)
	var modal := PanelContainer.new()
	modal.name = "CampaignDialog"
	screen.add_child(modal)
	_primary(modal)
	var trap := ModalFocus.attach(modal)
	_expect(screen, walk)
	var footer := HBoxContainer.new()
	footer.set_meta("modal_actions", true)
	modal.add_child(footer)
	var confirm := _primary(footer)
	_expect(screen, walk, "CampaignDialog: multiple")
	modal.hide()
	_expect(screen, walk)
	modal.show()
	confirm.disabled = true
	trap.free()
	_expect(screen, walk, "Screen: multiple")
	modal.name = "Custom"
	modal.set_meta("modal", true)
	_expect(screen, walk)
	Orders.wire_sound(other, "primary")
	_expect(screen, walk, "Screen: multiple")
	other.queue_free()
	_expect(screen, walk)
	screen.free()
