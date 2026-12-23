extends SceneTree
## Issue 4346 (Refs 4338, 4255): UI cleanup wave 2, headless.
##   1. Key bindings takes Settings' place in the pause menu and on the title, at 1920x1080, Normal (1.0) and Larger (1.3).
##      Settings hides while the drawer is up. Esc, Back, Done and a click beside it each bring Settings back with the
##      keyboard on its Key bindings row. Esc while a row listens only stops the listening. A new window size or UI scale
##      keeps Settings hidden, and the Settings that comes back is laid out like a freshly opened one. Closing Settings
##      takes the drawer along, and the next opening shows. All of it with motion on (the player's default) and at Normal
##      with Reduce Motion: Settings' entrance, still waiting for its frame or half way, never brings it back in sight.
##   2. The loss record, the debrief's loss list and timeline, and the ship stats read with no pipe or middot walls, and
##      the stats line up in two columns.
##   3. A victory where no protocol fired says nothing about it, and with no ship report has no empty report to open.
## Run: godot --headless --path godot --script res://ui/test/ui_cleanup_wave2_4346_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const Title := preload("res://main/title.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const Manifest := preload("res://ui/campaign/fleet_manifest.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const SIZE := Vector2i(1920, 1080)
const OTHER_SIZE := Vector2i(1600, 900)
const SCALES := [1.0, 1.3]
const WATCH_MS := 300   # past the kit's whole entrance (SCAN_TIME, 0.18 s)


class FakeMain extends Node:
	var settings := {"sound": false, "music": false, "quality": "low", "fullscreen": false, "tips": true, "ui_scale": 1.0,
		"reduce_motion": false}
	var saves := 0

	func has_campaign() -> bool: return false
	func campaign_has_save() -> bool: return false
	func world_bc7_available() -> bool: return true
	func _note_up() -> bool: return false
	func apply_volumes() -> void: pass
	func save_settings() -> void: saves += 1


# One set of verbs over the two screens that share the Settings drawer.
class Host extends RefCounted:
	var node: Node
	var pause := false

	func settings_panel() -> Control: return node.settings_panel if is_instance_valid(node.settings_panel) else null
	func drawer() -> Control: return node.key_bindings_drawer if is_instance_valid(node.key_bindings_drawer) else null
	func open_settings() -> void: node.call("open_settings" if pause else "_settings")
	func close_settings() -> void: node.call("close_settings" if pause else "_close_settings")
	func rebuild() -> void: node.call("rebuild" if pause else "_rebuild")
	func dim() -> Control: return node.root.find_child("PauseScrim", true, false) if pause else node.settings_dim


var C: Campaign
var ui: CampaignUI
var checks := 0
var fails := 0


func _init() -> void:
	Guard.arm(self, "ui_cleanup_wave2_4346_check", 180.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 4) -> void:
	for _i in n:
		await process_frame


func _esc() -> void:
	for down: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = KEY_ESCAPE
		e.physical_keycode = KEY_ESCAPE
		e.pressed = down
		root.push_input(e)
	await _frames()


func _run() -> void:
	root.size = SIZE
	for pause: bool in [true, false]:
		for scale: float in SCALES:
			await _check_nested(pause, scale, false)
		await _check_nested(pause, 1.0, true)
	UiScale.set_player(1.0)
	root.size = SIZE
	C = Campaign.new()
	var err := C.load_tables()
	check(err == "", "the campaign tables load: " + err)
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	ui = CampaignUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	ui.map3d.intel = MapIntel.new(C)
	await _check_stats()
	await _check_victory()
	await _check_debrief()
	ui.queue_free()
	await _frames()
	StaticCaches.clear_all()
	print("ui_cleanup_wave2_4346_check: %d checks, %d failed" % [checks, fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- 1: Key bindings over Settings

func _check_nested(pause: bool, scale: float, calm: bool) -> void:
	var tag := "%s at %.1f%s" % ["pause menu" if pause else "title", scale, ", Reduce Motion" if calm else ""]
	root.size = SIZE
	UiScale.set_player(scale)
	var main := FakeMain.new()
	main.settings["ui_scale"] = scale
	main.settings["reduce_motion"] = calm
	root.add_child(main)
	var host := Host.new()
	host.pause = pause
	if pause:
		host.node = PauseMenu.open(main)
	else:
		host.node = Title.new()
		host.node.main = main
		host.node.world_bc7_available = true
		root.add_child(host.node)
	await _frames()
	host.open_settings()
	await _frames(6)
	await _settled(host)
	check(host.settings_panel() != null and host.settings_panel().is_visible_in_tree(), tag + ": Settings opens")
	var fresh := _layout(host.settings_panel())

	# Key bindings asked for before Settings' entrance has started (the same frame), then while it is still dropping in
	for wait: int in [0, 2]:
		var at := "%s, Key bindings %s" % [tag, "in the same frame as Settings" if wait == 0 else "while Settings drops in"]
		host.close_settings()
		await _frames()
		host.open_settings()
		await _frames(wait)
		_keys_row(host).grab_focus()   # as a press on Configure does
		_keys_row(host).pressed.emit()
		await _stays_hidden(host, at)
		_check_covered(host, at)
		await _leave_keys(host, "Esc")
		_check_back(host, at)
		check(_layout(host.settings_panel()) == fresh, at + ": Settings comes back in its place")

	for way: String in ["Esc", "BackButton", "DoneButton", "a click beside it"]:
		var at := "%s, closed by %s" % [tag, way]
		await _open_keys(host, at)
		await _leave_keys(host, way)
		_check_back(host, at)

	await _open_keys(host, tag)
	host.drawer().start_listen(&"vs_brace")
	await _esc()
	check(host.drawer() != null and not host.drawer().is_listening(), tag + ": Esc on a listening row only stops the listening")
	_check_covered(host, tag + ", listening stopped")

	var old := host.drawer()
	host.rebuild()   # what a new UI scale does
	await _stays_hidden(host, tag + ", rebuilt")
	check(not is_instance_valid(old) and host.drawer() != null, tag + ": a rebuild brings Key bindings back")
	_check_covered(host, tag + ", rebuilt")
	await _leave_keys(host, "Esc")
	_check_back(host, tag + ", closed after a rebuild")
	check(_layout(host.settings_panel()) == fresh, tag + ": Settings rebuilt out of sight is laid out like a fresh one")

	await _open_keys(host, tag)
	old = host.drawer()
	root.size = OTHER_SIZE
	var until := Time.get_ticks_msec() + 5000   # the title waits a moment before it follows a new window size
	while is_instance_valid(old) and Time.get_ticks_msec() < until:
		await process_frame
	await _stays_hidden(host, tag + ", resized")
	check(not is_instance_valid(old) and host.drawer() != null, tag + ": a new window size rebuilds with Key bindings up")
	_check_covered(host, tag + ", resized")
	await _leave_keys(host, "DoneButton")
	_check_back(host, tag + ", closed after a resize")

	await _open_keys(host, tag)
	host.close_settings()
	await _frames()
	check(host.settings_panel() == null and host.drawer() == null, tag + ": closing Settings takes Key bindings along")
	if pause:
		check(host.node.card.visible and host.node.button("Settings").has_focus(), tag + ": and the menu is back on Settings")
	host.open_settings()
	await _frames(6)
	check(host.settings_panel() != null and host.settings_panel().is_visible_in_tree(), tag + ": Settings opens again, in sight")
	await _open_keys(host, tag)
	await _esc()
	await _esc()
	check(host.settings_panel() == null and host.drawer() == null, tag + ": Esc twice steps out through Settings")
	host.node.queue_free()
	main.queue_free()
	await _frames()


func _settled(host: Host) -> void:
	var until := Time.get_ticks_msec() + 3000
	while host.settings_panel().get_meta("t3_state", &"") != &"entered" and Time.get_ticks_msec() < until:
		await process_frame


# Every frame until the entrance would be over, not only the last one.
func _stays_hidden(host: Host, tag: String) -> void:
	var shown := 0
	var until := Time.get_ticks_msec() + WATCH_MS
	var frames := 0
	while frames < 6 or Time.get_ticks_msec() < until:
		await process_frame
		frames += 1
		if host.settings_panel() == null or host.settings_panel().visible:
			shown += 1
	check(shown == 0, "%s: Settings never shows behind Key bindings (%d of %d frames)" % [tag, shown, frames])


func _open_keys(host: Host, tag: String) -> void:
	var row := _keys_row(host)
	check(row != null, tag + ": Settings has the Key bindings row")
	row.grab_focus()
	row.pressed.emit()
	await _frames(6)
	check(host.drawer() != null, tag + ": Configure opens Key bindings")
	_check_covered(host, tag)


func _leave_keys(host: Host, way: String) -> void:
	if way == "Esc":
		await _esc()
	elif way.ends_with("Button"):
		(host.drawer().find_child(way, true, false) as Button).pressed.emit()
	else:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = true
		host.dim().gui_input.emit(e)
	await _frames()


func _check_covered(host: Host, tag: String) -> void:
	var panel := host.settings_panel()
	check(panel != null and not panel.visible, tag + ": Settings is hidden under Key bindings")
	check(host.drawer() != null and host.drawer().panel.is_visible_in_tree(), tag + ": Key bindings is in sight")
	var held := root.gui_get_focus_owner()
	check(held != null and host.drawer() != null and host.drawer().is_ancestor_of(held), "%s: the keyboard is in Key bindings (%s)" % [tag, held])


func _check_back(host: Host, tag: String) -> void:
	var panel := host.settings_panel()
	check(host.drawer() == null, tag + ": Key bindings is gone")
	check(panel != null and panel.is_visible_in_tree(), tag + ": Settings is back in sight")
	check(_keys_row(host) != null and _keys_row(host).has_focus(), "%s: the keyboard is on the Key bindings row (%s)" % [tag, root.gui_get_focus_owner()])


func _keys_row(host: Host) -> Button:
	if host.settings_panel() == null:
		return null
	for b: Button in host.settings_panel().find_children("*", "Button", true, false):
		if str(b.get_meta("setting_key", "")) == "key_bindings":
			return b
	return null


func _layout(panel: Control) -> Dictionary:
	var out := {"panel": panel.get_global_rect(), "list": (panel.find_child("SettingsScroll", true, false) as Control).get_global_rect()}
	for c: Control in panel.find_children("*", "Control", true, false):
		if c.has_meta("setting_key"):
			out[c.get_meta("setting_key")] = c.get_global_rect()
	return out


# ---------------------------------------------------------------- 2: no separator walls

func _plain(words: String) -> bool:
	return not (words.contains("|") or words.contains("·") or words.contains(String.chr(0x2014)))


func _new_run() -> void:
	C.META = C.defaultMeta()
	C.META["admirals"]["vex"] = true
	C.META["opts"]["playtestAll"] = false
	C.seed_rng(4346)
	C.newRun("vex", "sunward")
	C.modal_d = null


func _check_stats() -> void:
	_new_run()
	var ship: Dictionary = C.RUN["fleet"][0]
	var d = C.derive(ship)
	var want := ["Armor " + C.pct(d["armor"]), "Speed " + C.numstr(d["speed"]), "Turns " + C.numstr(d["turns"]), "Evasion " + C.numstr(d["ev"])]
	var stats: Array = Manifest.spec_lines(C, ship).filter(func(l): return l["k"] == "stat")
	check(stats.size() == 2 and stats.all(func(l): return _plain(l["t"])), "ship stats: the lines carry no middot (%s)" % str(stats))
	for scale: float in SCALES:
		for narrow: bool in [false, true]:
			var tag := "ship stats at %.1f%s" % [scale, ", narrow" if narrow else ""]
			var box := VBoxContainer.new()
			box.size.x = (260.0 if narrow else 420.0) * scale
			root.add_child(box)
			Manifest.append_specs(box, C, ship, scale, narrow)
			await _frames()
			var cells: Array = []
			for row in box.get_children().filter(func(n): return n.has_meta("stat_row")):
				cells.append_array(row.get_children())
			check(cells.map(func(l): return l.text) == want, "%s: every figure is shown (%s)" % [tag, str(cells.map(func(l): return l.text))])
			if cells.size() == 4:
				check(is_equal_approx(cells[0].global_position.x, cells[2].global_position.x)
					and is_equal_approx(cells[1].global_position.x, cells[3].global_position.x), tag + ": the facts line up in two columns")
				check(cells.all(func(l): return l.get_line_count() == 1 and box.get_global_rect().encloses(l.get_global_rect())), tag + ": each fact is whole on one line")
			box.queue_free()
			await _frames(1)


func _loss(i: int, ship: Dictionary) -> Dictionary:
	var cap: Dictionary = ship["cap"].duplicate(true)
	if not cap.has("callsign"):
		cap["callsign"] = ""
	return {"kind": "lost_ship", "ship_id": ship["uid"], "ship_name": "Pyre Witness %d" % (i + 1), "ship_class": str(C.HULLS[ship["tpl"]]["cls"]),
		"ship_template": ship["tpl"], "captain": cap, "killer_ship_id": "e1", "killer_ship_name": "Cordon", "killer_ship_class": "Destroyer",
		"weapon_id": "lance", "weapon_name": "Lance", "hazard_name": "", "round": 4 + i, "battle": 3, "sector": 1, "final_damage": 40.0, "assists": []}


func _check_debrief() -> void:
	_new_run()
	var R: Dictionary = C.RUN
	R["stats"] = {"battles": 3, "elites": 0, "bosses": 0, "kills": 9, "lost": 2}
	if not (R.get("timeline") is Array):
		R["timeline"] = []
	var records := []
	for i in 2:
		records.append(_loss(i, R["fleet"][i % R["fleet"].size()]))
		R["timeline"].append(records[i])
	for i in 3:
		C.tel("battle_end", {"kind": "battle", "result": "win", "lost": 2 if i == 2 else 0})
	C.endRun(false)
	await _frames(6)
	var page = ui.debrief
	check(is_instance_valid(page), "debrief: the run ends on its debrief")
	if not is_instance_valid(page):
		return
	page.open_detail("losses")
	await _frames()
	var lines := PackedStringArray()
	var buttons: Array[Button] = []
	for n in page.overlay.find_children("*", "", true, false):
		if n is Label:
			lines.append(n.text)
		elif n is Button:
			lines.append(n.text)
			if n.text.begins_with("Battle "):
				buttons.append(n)
	check(lines.size() > 0 and Array(lines).all(_plain), "debrief: the loss list has no pipe or middot (%s)" % str(lines))
	check(lines.has("Sector I: battle, win, 0 ships lost.") and lines.has("Sector I: battle, win, 2 ships lost."), "debrief: each battle reads as one sentence (%s)" % str(lines))
	var want: Array = records.map(func(r): return "Battle 3: %s, %s" % [r["ship_name"], r["captain"]["full_name"]])
	check(buttons.map(func(b): return b.text) == want, "debrief: each loss names its battle, ship and captain (%s)" % str(buttons.map(func(b): return b.text)))
	var chart := page.find_child("RunTimeline", true, false) as Control
	check(chart != null and lines.has(chart.tooltip_text.get_slice("\n", 0)), "debrief: the chart's hover and the list say the same words")
	if buttons.is_empty():
		return
	buttons[0].pressed.emit()
	await _frames()
	var card: Node = page.get_node_or_null("Killmail")
	check(card != null, "loss record: a loss opens its record")
	if card == null:
		return
	check((card.find_child("When", true, false) as Label).text == "Battle 3, round 4", "loss record: it says when (%s)" % card.find_child("When", true, false).text)
	check(card.find_children("*", "Label", true, false).all(func(l): return _plain(l.text)), "loss record: no pipe or middot on the card")


# ---------------------------------------------------------------- 3: nothing said about protocols that did not fire

func _check_victory() -> void:
	for fought: bool in [true, false]:
		var tag := "victory, no protocol fired" + ("" if fought else ", no ship report")
		_new_run()
		C.mapScreen()
		var node: Dictionary = C.RUN["map"]["cols"][0][0]
		node["rw"] = {"k": "cred"}
		C.RUN["pos"] = node["id"]
		C.RUN["curNode"] = node["id"]
		C.RUN["boons"] = [{"id": "a_aim", "r": 0}]
		var summary := {"cfg": {"kind": "battle", "node": node["id"], "winCred": 80}, "kills": 2, "rounds": 4, "lost": [], "xp": [], "wrecks": []}
		if fought:
			var ship: Dictionary = C.RUN["fleet"][0]
			summary["ship_rollups"] = {"p0": {"side": "player", "ship_uid": ship["uid"], "ship_name": ship["name"], "captain": ship["cap"], "kills": 2,
				"damage_dealt": 120.0, "damage_taken": 30.0, "lost": false, "hull_remaining": 50.0, "captain_xp": 3}}
			summary["lost_ship_records"] = []
			C.RUN["last_battle_report"] = {"ship_rollups": summary["ship_rollups"], "lost_ship_records": []}
		C.rewardFlow(summary)
		await _frames()
		check(C.modal_d != null and C.modal_d["kind"] == "victory", tag + ": the victory card is up")
		check(ui.modal_box.find_child("VictoryTally", true, false) != null, tag + ": the pay is on the card")
		var links := ui.modal_box.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("disclosure", "") == "Full battle report")
		var details := ui.modal_box.find_child("BattleReportDetails", true, false)
		check(links.size() == int(fought) and (details != null) == fought, "%s: %s" % [tag, "one report to open" if fought else "no empty report to open"])
		if fought and links.size() == 1:
			links[0].pressed.emit()
			await _frames()
			check(details.is_visible_in_tree() and details.find_child("SpotlightReport", true, false) != null, tag + ": the link opens the ship report")
		var words := PackedStringArray()
		for l in ui.modal_box.find_children("*", "", true, false):
			if l is Label or l is RichTextLabel:
				words.append(l.get_parsed_text() if l is RichTextLabel else l.text)
		check(not "\n".join(words).to_lower().contains("no protocol"), tag + ": no filler about protocols")
		C.close_modal()
		await _frames(2)
