extends SceneTree
# Issue 1217 phase 1: the orders kit and the front-end fixes, headless.
#   - kit labels wrap inside their container and a short one keeps its width; kit buttons play their cue on press;
#   - Esc closes Settings (saving) and Credits on the title; changing the UI scale keeps focus on that row; Settings fits
#     the window at Larger with no scroll; every settings name wraps; the toast grows up from a fixed bottom gap; Credits
#     names every font the game ships;
#   - Esc goes Back on the faction and admiral page, Progression, Help and Lineage, and is harmless on the aspect page;
#     a campaign Back button plays the back cue; at Larger every admiral card keeps its width (no name widens it);
#   - the faction music preview picks each faction's own track.
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Title := preload("res://main/title.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const Portraits := preload("res://portraits/portraits.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Choice := preload("res://ui/campaign/choice_button.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: music.json and stem_pairs.json keep the old stems
const MapChart := preload("res://ui/campaign/map3d.gd")
const RowHover := preload("res://ui/campaign/row_hover.gd")
const Podium := preload("res://ui/campaign/flagship_podium.gd")
const FrontEndShots := preload("res://ui/test/front_end_shots.gd")
const ShipView := preload("res://render/ship_view.gd")
const WorldShaders := preload("res://world/world_shaders.gd")
const HollowSunShader := preload("res://world/sky/hollow_sun_shader.gd")
var fails := 0


class FakeSound extends Node:
	var heard: Array = []
	func play(n: String, _o := {}) -> void:
		heard.append(n)

class TestChart extends MapChart:
	var pointed := ""
	var flown := ""
	func _ready() -> void: set_process(false)
	func _node_at(_position: Vector2) -> String: return pointed
	func _paint_lanes() -> void: pass
	func fly_to(id: String) -> void: flown = id


class FakeMusic extends Node:
	var music = self
	var previews := []
	var calls := []
	func play_faction_preview(fac: String) -> void: previews.append(fac)
	func play_map(sector := 1) -> void: calls.append("map:%d" % sector)
	func play_yard(sector := 0) -> void: calls.append("yard:%d" % sector)
	func play_title() -> void: calls.append("title")
	func play_end() -> void: calls.append("end")


class FakeMain extends Node:
	var settings := {"volume": 0.8, "sound": true, "reduce_flashing": false, "shake": 1.0, "speed": 1.0, "tips": true, "fullscreen": true, "quality": "max", "ai": "standard", "follow": true, "music": true, "music_volume": 0.7, "cine": "key", "brisk_camera": false, "movement": "cinematic", "taa": false, "ui_scale": 1.0, "reduce_motion": false}
	var args := {}
	var saves := 0
	var camp_on := false
	func has_campaign() -> bool: return camp_on
	func campaign_has_save() -> bool: return false
	func save_settings() -> void:
		saves += 1
		UiScale.set_player(settings["ui_scale"])
	var runs := []
	func new_run(o := {}) -> void: runs.append(o)
	func quick_battle() -> void: pass
	func quit_clean(_c := 0) -> void: pass


class TestPlaytestTitle extends Title:
	func _save_summary() -> Dictionary:
		return {"has_run": false, "brokenRun": false, "preview": "", "used_backup": false, "playtest": true}


func check(ok: bool, message: String) -> void:
	if ok: print("PASS: " + message)
	else: fails += 1; printerr("FAIL: " + message)


func frames(n := 3) -> void:
	for i in n: await process_frame


# one press and release of an input action, through the real GUI (focus moves, Accept presses the focused button)
func press(action: String) -> void:
	for down in [true, false]:
		var e := InputEventAction.new(); e.action = action; e.pressed = down
		root.push_input(e)
		await process_frame


func esc() -> InputEventKey:
	var e := InputEventKey.new(); e.keycode = KEY_ESCAPE; e.physical_keycode = KEY_ESCAPE; e.pressed = true
	return e


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	root.size = Vector2i(1920, 1080); root.content_scale_size = Vector2i.ZERO
	var snd := FakeSound.new(); root.add_child(snd); Kit.sound = snd
	await kit_checks(snd)
	await title_checks(snd)
	await campaign_checks(snd)
	await flagship_checks()
	c37_caption_checks()
	music_checks()
	showcase_checks()
	Kit.sound = null; UiScale.set_player(1.0)
	print("Front end: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)


func c37_caption_checks() -> void:
	var source_commit := "a1b2c3d4e5f67890123456789abcdef0123456789"
	var expected := "C37, run 2, a1b2c3d4e5f6"
	check(FrontEndShots.c37_caption("a1b2c3d", source_commit) == expected
		and FrontEndShots.c37_caption(source_commit, source_commit) == expected,
		"C37 short and full tags produce the provenance commit caption")
	check(FrontEndShots.c37_caption("a1b2c3d4e5f7", source_commit).is_empty(),
		"C37 rejects a valid-looking tag from a different commit")
	check(FrontEndShots.c37_caption("", source_commit).is_empty()
		and FrontEndShots.c37_caption("a1b2c3d", "").is_empty(),
		"C37 rejects missing reviewed commit or provenance")


class PodiumCampaign extends RefCounted:
	var HULLS := {"c37_check_hull": {"cls": "Cruiser"}}

	func factionOfTpl(_tpl: String) -> String:
		return "sunward"


func _projected_hull_bounds(camera: Camera3D, view: ShipView, yaw: float) -> Rect2:
	var bounds := Rect2()
	var first := true
	for x in [-view.L * 0.5, view.L * 0.5]:
		for y in [-view.half_h, view.half_h]:
			for z in [-view.half_w, view.half_w]:
				var corner := Vector3(x, y, z).rotated(Vector3.UP, deg_to_rad(yaw))
				var point := camera.unproject_position(view.visual_position() + corner)
				bounds = Rect2(point, Vector2.ZERO) if first else bounds.expand(point)
				first = false
	return bounds


func _full_turn_fits(podium: Podium, view: ShipView) -> bool:
	var stage := Rect2(Vector2.ZERO, Vector2(podium._vp.size))
	for angle in range(0, 360, 15):
		if not stage.encloses(_projected_hull_bounds(podium._camera, view, float(angle))):
			return false
	return true


func flagship_checks() -> void:
	var C := PodiumCampaign.new()
	var tpl := "c37_check_hull"
	var ship := {"uid": "c37", "tpl": tpl}
	# A cached model proves engine placement without requiring the PC's installed hull cache.
	var model := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(1.0, 0.22, 0.36)
	model.mesh = mesh
	var nozzle := Marker3D.new()
	nozzle.name = "hp_eng_1"
	nozzle.position = Vector3(-0.5, 0.0, 0.08)
	nozzle.rotation_degrees.y = 90.0
	model.add_child(nozzle)
	nozzle.owner = model
	var scene := PackedScene.new()
	var packed := scene.pack(model)
	model.free()
	var path := "res://ui/test/c37_cached_fixture.tscn"
	scene.take_over_path(path)
	check(packed == OK, "C37 hull fixture packs")
	var saved = ShipView._manifest
	ShipView._manifest = {"ships": {tpl: {"res": path}}}

	var podium := Podium.new()
	podium.size = Vector2(1150, 864)
	podium.setup(C, ship, Color.ORANGE_RED)
	root.add_child(podium)
	await frames(2)
	var world := podium._vp.get_child(0) as Node3D
	var star := world.get_node_or_null("DeadStar") as Node3D
	var disc := false
	var lens := false
	if star != null:
		for node in star.find_children("*", "MeshInstance3D", true, false):
			var material := (node as MeshInstance3D).material_override as ShaderMaterial
			if material != null:
				disc = disc or material.shader.code == HollowSunShader.shared_disc_shader(WorldShaders.DISC)
				lens = lens or material.shader.code == HollowSunShader.shared_lens_shader(WorldShaders.LENS)
	var needs_lens := RenderingServer.get_current_rendering_method() != "gl_compatibility"
	var core := star.get_child(0) as MeshInstance3D if star != null else null
	check(core != null and core.mesh is SphereMesh and disc and (lens or not needs_lens),
		"C37 uses the battle Hollow Sun core, disc and lens")
	check(star != null and podium._camera.to_local(star.global_position).z < podium._camera.to_local(Vector3.ZERO).z,
		"C37 places the real star behind the ship in the same viewport")
	var key := world.get_node_or_null("ThreeQuarterKey") as DirectionalLight3D
	check(key != null and absf(key.rotation_degrees.y) > 30.0 and key.rotation_degrees.x < -10.0,
		"C37 key light arrives from above and one side")
	check(podium.installed and podium.is_processing() and not podium._pivot.get_children().is_empty(),
		"C37 loads and turns an installed hull")
	if podium.installed:
		var view := podium._pivot.get_child(0) as ShipView
		var glow := view.get_node_or_null("EngineGlow_hp_eng_1") as Sprite3D
		var hp := view.hull.find_child("hp_eng_1", true, false) as Node3D
		check(glow != null and hp != null and glow.visible and glow.modulate.a > ShipView.PILOT_GLOW
			and glow.position.distance_to(view.to_local(hp.global_position)) < view.L * 0.015
			and not (view.engines[0] as Sprite3D).visible,
			"C37 lights the engine exit and hides the guessed stern glows")
		var yaw := podium._pivot.rotation_degrees.y
		podium._process(1.0)
		check(is_equal_approx(podium._pivot.rotation_degrees.y - yaw, Podium.TURN_DEG_PER_S),
			"C37 turns at the slow showcase rate")
		var old_camera := Camera3D.new()
		world.add_child(old_camera)
		old_camera.fov = 30.0
		old_camera.look_at_from_position(view.L * Vector3(0.0, 0.55, 1.9), Vector3.DOWN * view.L * 0.04)
		var before := _projected_hull_bounds(old_camera, view, -35.0)
		var after := _projected_hull_bounds(podium._camera, view, Podium.START_YAW)
		var area_ratio := after.get_area() / maxf(before.get_area(), 1.0)
		check(area_ratio >= 1.75 and _full_turn_fits(podium, view),
			"C37 opening frame has about twice the old projected bounds area (%.2fx) and the whole turn fits" % area_ratio)
		old_camera.queue_free()
		var wide_fov := podium._camera.fov
		podium.size = Vector2(630, 800)
		await frames(2)
		check(podium._camera.fov > wide_fov and _full_turn_fits(podium, view),
			"C37 keeps the whole turn in frame as the stage narrows")

	var still := Podium.new()
	root.add_child(still)
	still.size = Vector2(1150, 864)
	still.setup(C, ship, Color.ORANGE_RED, true)
	await frames(3)
	check(still.installed and not still.is_processing() and is_equal_approx(still._pivot.rotation_degrees.y, Podium.START_YAW),
		"C37 Reduce motion holds the starting three-quarter pose")
	ShipView._manifest = {}
	var fallback := Podium.new()
	root.add_child(fallback)
	fallback.size = Vector2(1150, 864)
	fallback.setup(C, ship, Color.ORANGE_RED)
	check(not fallback.installed and fallback._vp.get_child(0).has_node("DeadStar"),
		"C37 keeps the live star when the installed hull is missing")
	ShipView._manifest = saved
	fallback.queue_free()
	still.queue_free()
	podium.queue_free()
	await frames()


func kit_checks(snd: FakeSound) -> void:
	var banks := [GS.button_boxes(1.0), GS.finish_boxes(1.0), GS.lit_boxes(1.0, GS.TEXT),
		GS.sheet_jump_boxes(1.0), GS.row_boxes(1.0, true), GS.jump_boxes(1.0), Kit.button_boxes(1.0)]
	for i in banks.size():
		var bank: Dictionary = banks[i]
		var distinct := false
		if bank["pressed"] is StyleBoxTexture and bank["hover"] is StyleBoxTexture:
			distinct = (bank["pressed"] as StyleBoxTexture).texture != (bank["hover"] as StyleBoxTexture).texture
		else:
			distinct = bank["pressed"].bg_color != bank["hover"].bg_color or bank["pressed"].border_color != bank["hover"].border_color
		check(distinct, "button style %d has distinct pressed feedback" % i)
	check((banks[2]["hover"] as StyleBoxTexture).texture != (banks[2]["normal"] as StyleBoxTexture).texture, "outlined action changes on hover")
	check((banks[3]["disabled"] as StyleBoxTexture).texture != (banks[3]["normal"] as StyleBoxTexture).texture, "disabled sheet action uses muted disabled texture")
	await choice_checks()
	var box := VBoxContainer.new(); box.size = Vector2(200, 400); box.custom_minimum_size.x = 200; root.add_child(box)
	var long := Kit.label("Temporal AA (smoother edges, softer motion) and a few more words to be sure", 18, 1.0)
	var short := Kit.label("Sound", 18, 1.0)
	var row := HBoxContainer.new(); box.add_child(row); row.add_child(short)
	box.add_child(long)
	await frames()
	check(long.size.x <= 201.0 and long.get_line_count() > 1, "a long kit label wraps inside a 200 px column (%d px, %d lines)" % [int(long.size.x), long.get_line_count()])
	check(short.get_line_count() == 1 and short.size.x >= Kit.body_font().get_string_size("Sound", HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x, "a short kit label keeps its natural width on one line")
	box.queue_free()
	for pair in [["primary", "ui_confirm"], ["quiet", "ui_click"], ["back", "ui_cancel"]]:
		snd.heard.clear()
		var b := Kit.button("Go", 1.0, pair[0])
		b.pressed.emit()
		check(snd.heard == [pair[1]], "a %s kit button plays %s on press" % [pair[0], pair[1]])
		b.free()
	snd.heard.clear()
	var l := Kit.link("Credits", 1.0)
	l.mouse_entered.emit(); l.pressed.emit()
	check(snd.heard == ["ui_hover", "ui_click"], "a kit link plays the hover cue, then the press cue")
	l.free()


func choice_checks() -> void:
	var b := Choice.new()
	var cb := GS.button_boxes(1.0)
	var n: StyleBox = cb["normal"]
	var h: StyleBox = cb["hover"]
	var down: StyleBox = cb["pressed"]
	b.setup(n, h, down, false)
	root.add_child(b)
	b.size = Vector2(200, 100)
	var hits := [0]
	b.pressed.connect(func(): hits[0] += 1)
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	var motion := InputEventMouseMotion.new(); motion.position = Vector2(20, 20)
	root.push_input(motion)
	e.position = motion.position
	e.pressed = true
	root.push_input(e)
	check(hits[0] == 0 and b.get_theme_stylebox("panel") == down, "choice shows a press without firing on mouse-down")
	motion.position = Vector2(220, 20); root.push_input(motion)
	e.position = motion.position; e.pressed = false
	root.push_input(e)
	check(hits[0] == 0, "choice can be dragged out to cancel")
	motion.position = Vector2(20, 20); root.push_input(motion)
	e.position = motion.position; e.pressed = true
	root.push_input(e)
	e.pressed = false
	root.push_input(e)
	var key := InputEventKey.new(); key.keycode = KEY_SPACE; key.pressed = true
	root.push_input(key)
	check(hits[0] == 1 and b.disabled, "choice fires once across click and keyboard")
	b.queue_free()


func action(root_node: Node, act: String, arg: String) -> Control:
	for b in root_node.find_children("*", "Control", true, false):
		if b.get_meta("press_act", "") == act and b.get_meta("press_arg", "") == arg:
			return b
	return null


func set_scroll(sc: ScrollContainer) -> int:
	var bar := sc.get_v_scroll_bar()
	sc.scroll_vertical = mini(150, int((bar.max_value - bar.page) * 0.5))
	return sc.scroll_vertical


func scrolled(sc: ScrollContainer, saved: int) -> bool:
	return saved > 0 and abs(sc.scroll_vertical - saved) <= 1


func title_checks(snd: FakeSound) -> void:
	var m := FakeMain.new(); root.add_child(m)
	m.settings["ui_scale"] = 1.3; UiScale.set_player(1.3)
	m.settings.erase("brisk_camera")
	var t := Title.new(); t.main = m; root.add_child(t)
	await frames()
	# Close before the next-frame entrance callback. A freed lambda capture logs an engine error even if the UI closes.
	var errors := preload("res://main/main.gd").ErrCount.new()
	OS.add_logger(errors)
	t._settings()
	var drawer: WeakRef = weakref(t.settings_panel)
	t._close_settings()
	await frames(2)
	OS.remove_logger(errors)
	check(drawer.get_ref() == null and t.settings_panel == null and errors.n == 0,
		"same-frame Settings close frees the drawer without errors (%s)" % str(errors.first))
	var vs := Vector2(root.size)
	t._settings(); await frames(5)
	await create_timer(0.35).timeout   # the drawer's slide
	var pr: Rect2 = t.settings_panel.get_global_rect()
	check(absf(pr.end.x - vs.x) <= 1.0 and pr.position.y <= 1.0 and absf(pr.end.y - vs.y) <= 1.0, "Settings is a full-height drawer on the right edge (%s)" % str(pr))
	var screen := Rect2(Vector2.ZERO, vs).grow(0.5)
	check(screen.encloses(pr), "Settings fits the 1920x1080 window at Larger (bottom %d)" % int(pr.end.y))
	check(t.settings_dim.color.a <= 0.5, "the dim behind a drawer is light (%.2f), so the battle stays in view" % t.settings_dim.color.a)
	var sc: ScrollContainer = t.settings_panel.find_children("*", "ScrollContainer", true, false)[0]
	check(sc.get_v_scroll_bar().max_value <= sc.size.y + 1.0, "Settings needs no scrolling at Larger (%d over %d)" % [int(sc.get_v_scroll_bar().max_value), int(sc.size.y)])
	var unwrapped := 0; var rows := 0
	for r in t.settings_panel.find_children("*", "HBoxContainer", true, false):
		if r.has_meta("row_label"):
			rows += 1
			var lb: Label = r.get_child(0)
			if lb.autowrap_mode == TextServer.AUTOWRAP_OFF or lb.get_global_rect().end.x > r.get_child(1).get_global_rect().position.x: unwrapped += 1
	var expected_rows := 0
	for section in Title.SETTINGS_LAYOUT:
		expected_rows += section[2].size()
	check(rows == expected_rows and unwrapped == 0, "all %d settings names wrap and stay clear of their control (%d rows, %d bad)" % [expected_rows, rows, unwrapped])
	var xs := {}
	for c in t.settings_panel.find_children("*", "Control", true, false):
		if c.has_meta("setting_key"): xs[int(round(c.size.x))] = true
	check(xs.size() == 1, "every settings control is one width (%s)" % str(xs.keys()))
	# the UI scale row keeps focus through the rebuild
	var us: Button = null
	var brisk: Button = null
	for c in t.settings_panel.find_children("*", "Button", true, false):
		if c.get_meta("setting_key", "") == "ui_scale": us = c
		if c.get_meta("setting_key", "") == "brisk_camera": brisk = c
	check(brisk != null and brisk.text == "Off", "Title Settings shows Brisk camera Off when the saved key is missing")
	if brisk != null:
		var before := m.saves
		brisk.pressed.emit()
		check(brisk.text == "On" and m.settings["brisk_camera"] and m.saves == before + 1, "the Brisk camera row saves its new setting")
	us.grab_focus(); us.pressed.emit(); await frames(6)
	var fo := root.gui_get_focus_owner()
	check(fo != null and fo.get_meta("setting_key", "") == "ui_scale" and t.settings_panel != null, "changing the UI scale keeps focus on the UI scale row")
	check(str(m.settings["ui_scale"]) == "0.9", "the UI scale cycled from Larger to Small")
	# Esc closes and saves Settings
	var saves := m.saves; snd.heard.clear()
	t._unhandled_input(esc()); await frames()
	check(t.settings_panel == null and t.settings_dim == null and m.saves == saves + 1, "Esc closes Settings and saves")
	check(snd.heard.has("ui_cancel"), "Esc on Settings plays the back cue")
	# phase 2 title: one ember action first, every other entry a quiet link, all in the left column
	var kids: Array = t.menu.get_children().filter(func(c): return c is Button)
	var primaries := 0
	for b in kids:
		if b.get_meta("kit_sound", "") == "primary": primaries += 1
	check(kids.size() >= 6 and kids[0].get_meta("kit_sound", "") == "primary" and primaries == 1, "the title has exactly one ember action, first (%d entries)" % kids.size())
	check(t.menu.get_global_rect().end.x < vs.x * 0.45, "the title menu stays in the left column")
	# ST-4 (issue 3892): the Tier 3 utility frame, even hairline rows, Esc Back and Key bindings at the foot of Battle
	t._settings(); await frames(6)
	check(t.settings_panel.get_meta("t3_style", &"") == T3.UTILITY and t.settings_panel.get_theme_stylebox("panel") is StyleBoxTexture,
		"Settings sits in the Tier 3 utility frame (60-degree chamfers)")
	var frames_by_section := {}
	var heights := {}
	var battle_last := ""
	for sec in Title.SETTINGS_LAYOUT:
		if sec[0] == "Battle": battle_last = str(sec[2][-1][1])
	var hair_ok := true
	for fr in t.settings_panel.find_children("*", "PanelContainer", true, false):
		if not fr.has_meta("row"): continue
		var r: HBoxContainer = fr.get_meta("row")
		var lb: Label = r.get_child(0)
		var last := false
		for sec in Title.SETTINGS_LAYOUT:
			if str(sec[2][-1][1]) == str(r.get_meta("row_label")): last = true
		var bw: int = (fr.get_theme_stylebox("panel") as StyleBoxFlat).border_width_bottom
		hair_ok = hair_ok and (bw == 0 if last else bw >= 1)
		if lb.get_line_count() == 1: heights[int(round(fr.size.y))] = true
	check(hair_ok, "every settings row has its hairline except the last row of a section")
	check(heights.size() == 1, "one-line settings rows are evenly spaced (%s)" % str(heights.keys()))
	check(battle_last == "Key bindings", "Key bindings is the last Battle row")
	var keys_btn: Button = null
	var esc_back: Button = null
	for c in t.settings_panel.find_children("*", "Button", true, false):
		if c.get_meta("setting_key", "") == "key_bindings": keys_btn = c
		if c.name == "BackButton": esc_back = c
	check(keys_btn != null and keys_btn.text == "Configure" and keys_btn.get_node_or_null("NextChoice") != null, "Key bindings reads Configure with its chevron")
	check(esc_back != null and esc_back.text == "Back" and esc_back.get_child_count() == 0 and esc_back.tooltip_text == "Back (Esc)", "the footer's Back wears no key and names Esc on its hover")
	if esc_back != null:
		var s0 := m.saves
		esc_back.pressed.emit(); await frames()
		check(t.settings_panel == null and m.saves == s0 + 1, "Back closes Settings and saves, like the Esc key")
	t._settings(); await frames(4)
	for c in t.settings_panel.find_children("*", "Button", true, false):
		if c.get_meta("setting_key", "") == "key_bindings": keys_btn = c
	if keys_btn != null:
		m.runs.clear()
		keys_btn.pressed.emit(); await frames()
		check(t.key_bindings_drawer != null and is_instance_valid(t.key_bindings_drawer) and m.runs.is_empty(),
			"Configure opens the Key bindings rebinding drawer instead of How to play (%s)" % str(m.runs))
		t._close_key_bindings(); await frames()
		t._close_settings(); await frames()
	# a click on the dim closes a drawer like Esc
	t._settings(); await frames()
	var click := InputEventMouseButton.new(); click.button_index = MOUSE_BUTTON_LEFT; click.pressed = true
	t.settings_dim.gui_input.emit(click); await frames()
	check(t.settings_panel == null, "a click beside the Settings drawer closes it")
	root.size = Vector2i(1000, 900)
	UiScale.set_player(1.4); m.settings["ui_scale"] = 1.4; m.settings["reduce_motion"] = true
	t._rebuild(); await frames()
	t._settings(); await frames(6)
	var narrow_scroll := t.settings_panel.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
	var settings_done := t.settings_panel.find_children("*", "Button", true, false).filter(func(b): return b.text == "Done")
	var narrow_bar := narrow_scroll.get_v_scroll_bar()
	var drawer_bottom: float = t.settings_panel.get_global_rect().end.y
	check(narrow_bar.max_value > narrow_bar.page and drawer_bottom <= root.size.y + 1
		and settings_done.size() == 1 and settings_done[0].get_global_rect().end.y <= root.size.y + 1,
		"Settings keeps Done and its bottom padding inside the window when the list scrolls (drawer ends at %.0f)" % drawer_bottom)
	t._close_settings()
	root.size = Vector2i(1920, 1080); await frames()
	# Credits: Esc closes it, and it names every font the game ships
	t._credits(); await frames()
	var text := t.credits_bbcode()
	var missing: Array = []
	for f in Kit.FONT_FACES: if not text.contains(f) or not FileAccess.file_exists(Kit.FONT_FACES[f]): missing.append(f)
	for d in Kit.FONT_DIRS:
		for fn in DirAccess.get_files_at(d):
			if not fn.ends_with(".ttf"): continue
			var covered := false
			for f in Kit.FONT_FACES: if fn.begins_with(str(f).replace(" ", "")): covered = true
			if not covered: missing.append(fn)
	check(missing.is_empty(), "Credits names every shipped font (missing: %s)" % str(missing))
	t._unhandled_input(esc()); await frames()
	check(t.credits_panel == null and t.settings_dim == null, "Esc closes Credits")
	# the toast grows upwards from its bottom gap
	m.settings["ui_scale"] = 1.3; UiScale.set_player(1.3); t._rebuild(); await frames()
	t.toast("A long notice that has to wrap onto a second and a third line at the larger interface scale, so it shows how the toast grows when it holds more words than one line")
	await frames()
	var tr: Rect2 = t.toast_lbl.get_global_rect()
	check(t.toast_lbl.grow_vertical == Control.GROW_DIRECTION_BEGIN and tr.end.y <= vs.y - 1 and t.toast_lbl.get_line_count() > 1, "a wrapped toast grows up and stays on screen (bottom %d of %d)" % [int(tr.end.y), int(vs.y)])
	# Issue 4388 (note_016-copy): live title playtest notice uses honest unlocked copy
	m.camp_on = true
	var pt_title := TestPlaytestTitle.new(); pt_title.main = m; root.add_child(pt_title)
	await frames()
	check(pt_title.playtest_lbl != null and pt_title.playtest_lbl.text.contains("Playtest: every admiral, hull and variant unlocked")
		and not pt_title.playtest_lbl.text.contains("carriers and battleships"),
		"live title playtest notice uses honest unlocked copy")
	pt_title.queue_free(); m.camp_on = false
	t.queue_free(); m.queue_free(); UiScale.set_player(1.0)
	await frames()


func map_pref_checks() -> void:
	var saved_path := UI.prefs_path
	UI.prefs_path = "user://front_end_map_%d.json" % OS.get_process_id()
	var ui := UI.new()
	# Simulate a map opened before the Graphics change, without writing the player's settings.
	var graphics := "low" if preload("res://main/player_settings.gd").read_saved().get("quality") == "low" else "high"
	ui.map_quality = "high" if graphics == "low" else "low"
	ui.set_fleet_hidden(true)
	check(UI.read_map_prefs() == {"fleet_hidden": true} and ui._load_map_quality() == graphics,
		"Hide fleet leaves map detail following Graphics (%s)" % graphics)
	ui.set_map_quality(ui.map_quality)
	ui.set_fleet_hidden(false)
	check(ui._load_map_quality() == ui.map_quality and UI.read_map_prefs().get("fleet_hidden") == false,
		"Show fleet preserves an explicit map detail choice")
	ui.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(UI.prefs_path))
	UI.prefs_path = saved_path


func campaign_checks(snd: FakeSound) -> void:
	map_pref_checks()
	for id in ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]:
		var texture := Portraits.faction_crest(id)
		check(texture != null and texture.get_size() == Vector2(512, 512), "%s crest loads at 512x512" % id)
	var C = Campaign.new(); var err = C.load_tables()
	if err != "": check(false, "campaign tables load: " + err); return
	C.persist_on = false; C.fixed_clock = true; C.teaching_tips = false
	UiScale.set_player(1.3)
	var ui = UI.new(); root.add_child(ui); ui.bind(C); ui.use_3d_map = false
	await frames()
	var prev_playtest: bool = C.playtest_default
	C.playtest_default = true; C.titleScreen(); await frames()
	var title_labels: Array = ui.page_box.find_children("*", "Label", true, false).map(func(l): return (l as Label).text)
	check(title_labels.any(func(s): return str(s).contains("Playtest: every admiral, hull and variant unlocked"))
		and not title_labels.any(func(s): return str(s).contains("carriers and battleships")),
		"campaign title playtest notice uses honest unlocked copy")
	C.playtest_default = prev_playtest
	C.act("newRunScreen"); await frames(4)
	check(str(C.page["kind"]) == "admiral", "the setup page opens")
	var mus := FakeMusic.new(); mus.name = "Main"; root.add_child(mus); await frames()
	var bad := []
	for fac in C.RUN_FACTIONS:
		C.act("pickFaction", str(fac)); await frames(3)
		var tops := {}; var bots := {}; var ws := {}
		for cd in ui._desk_cards:
			var r: Rect2 = (cd as Control).get_global_rect()
			tops[int(round(r.position.y))] = true; bots[int(round(r.end.y))] = true; ws[int(round(r.size.x))] = true
		var sc: ScrollContainer = null
		for n in ui.page_box.find_children("*", "ScrollContainer", true, false): sc = n; break
		var fits: bool = sc != null and sc.get_v_scroll_bar().max_value <= sc.size.y + 1.0
		if ui._desk_cards.is_empty() or bots.size() > tops.size() or ws.size() != 1 or not fits:
			bad.append("%s(cards %d, rows %d, bottoms %d, widths %s, fits %s)" % [fac, ui._desk_cards.size(), tops.size(), bots.size(), str(ws.keys()), str(fits)])
	check(bad.is_empty(), "at Larger every faction's desk fits with no scroll and its admiral cards line up: one width, one bottom per row (%s)" % str(bad))
	check(mus.previews.size() >= C.RUN_FACTIONS.size() - 1 and mus.previews.has(str(C.picked_faction)), "picking a faction plays its music preview (%s)" % str(mus.previews))
	var crest_tab: Button = null
	var crest_label: Label = null
	var crest: TextureRect = null
	for button in ui.page_box.find_children("*", "Button", true, false):
		var labels: Array[Node] = button.find_children("*", "Label", true, false)
		var crests: Array[Node] = button.find_children("*", "TextureRect", true, false)
		if labels.size() != 1 or crests.size() > 1: continue   # at Larger the six tabs drop their crests together (issue 3891)
		if labels[0].text != C.FACTIONS["sunward"]["n"]: continue
		crest_tab = button; crest_label = labels[0]; crest = crests[0] if crests.size() == 1 else null
		break
	if crest_tab != null: crest_tab.grab_focus()
	await frames()
	check(crest_tab != null and crest_label.get_theme_color("font_color") == GS.TEXT and (crest == null or crest.modulate.a == 1.0),
		"focusing a faction tab lights its crest and name")
	root.size = Vector2i(1280, 1024); ui._dirty = true; await frames(4)   # a 5:4 window at Larger is the tightest 831-tall case
	var sc5: ScrollContainer = null
	for n in ui.page_box.find_children("*", "ScrollContainer", true, false): sc5 = n; break
	var over := -1.0
	if sc5 != null: over = sc5.get_v_scroll_bar().max_value - sc5.size.y
	check(sc5 != null and over <= 1.0, "at Larger the desk also fits a 1280x1024 window with no scroll (over by %d px)" % int(over))
	root.size = Vector2i(1920, 1080); ui._dirty = true; await frames(4)
	# issue 1261: Run options opened by keyboard holds the focus; Tab and Accept never reach the desk behind it; Esc closes
	# it and the focus goes back to Run options
	var ro_btn: Control = ui.page_box.find_child("RunOptionsButton", true, false)
	if ro_btn != null: ro_btn.grab_focus()
	await frames()
	await press("ui_accept"); await frames(4)
	var dr: Node = ui.page_box.find_child("RunOptionsDrawer", true, false)
	var fo: Control = root.gui_get_focus_owner()
	check(ui.desk_opts_open and dr != null and fo != null and dr.is_ancestor_of(fo), "Accept on Run options opens the drawer and focus starts inside it (%s)" % (str(fo.name) if fo != null else "none"))
	var fac_before := str(C.picked_faction); var adm_before := str(C.picked_admiral); var escaped := []
	for i in 24:
		await press("ui_focus_next"); await frames(2)
		dr = ui.page_box.find_child("RunOptionsDrawer", true, false); fo = root.gui_get_focus_owner()
		if dr == null or fo == null or not dr.is_ancestor_of(fo): escaped.append(str(fo.name) if fo != null else "none")
	for i in 6:
		await press("ui_focus_prev"); await frames(2)
		dr = ui.page_box.find_child("RunOptionsDrawer", true, false); fo = root.gui_get_focus_owner()
		if dr == null or fo == null or not dr.is_ancestor_of(fo): escaped.append(str(fo.name) if fo != null else "none")
	check(escaped.is_empty(), "Tab and Shift+Tab stay inside the open drawer (left it for %s)" % str(escaped))
	ui.page_box.find_child("MapTrialToggle", true, false).grab_focus(); await frames()
	var trial0: bool = C.map_trial_choice
	await press("ui_accept"); await frames(4)
	dr = ui.page_box.find_child("RunOptionsDrawer", true, false); fo = root.gui_get_focus_owner()
	check(C.map_trial_choice != trial0 and dr != null and fo != null and str(fo.name) == "MapTrialToggle", "Accept inside the drawer changes its option and the focus stays on that control after the redraw (%s)" % (str(fo.name) if fo != null else "none"))
	if C.map_trial_choice != trial0: C.act("optMapTrial", "1" if trial0 else "0"); await frames(3)
	C.META["stats"]["losses"] = 1
	C.act("pickFaction", str(C.picked_faction)); await frames()
	dr = ui.page_box.find_child("RunOptionsDrawer", true, false)
	var heat_id := str(C.HEAT.keys()[-1])
	var heat := action(dr, "optHeat", heat_id)
	var options_scroll := dr.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
	var option_offset := set_scroll(options_scroll)
	if heat != null:
		heat.grab_focus()
		var enter := InputEventKey.new(); enter.keycode = KEY_ENTER; enter.pressed = true
		root.push_input(enter)
	await frames(5)
	dr = ui.page_box.find_child("RunOptionsDrawer", true, false)
	options_scroll = dr.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
	check(C.run_opt["heat"].has(heat_id) and scrolled(options_scroll, option_offset)
		and root.gui_get_focus_owner() == action(dr, "optHeat", heat_id), "a Threat toggle keeps Run Options scroll and focus")
	check(str(C.picked_faction) == fac_before and str(C.picked_admiral) == adm_before and str(C.page["kind"]) == "admiral", "nothing on the desk behind the drawer was pressed")
	var ro_open: bool = ui.desk_opts_open
	ui._unhandled_input(esc()); await frames(4)
	fo = root.gui_get_focus_owner()
	check(ro_open and not ui.desk_opts_open and str(C.page["kind"]) == "admiral" and fo != null and str(fo.name) == "RunOptionsButton",
		"Esc closes the Run options drawer first, stays on the desk, and gives focus back to Run options (%s)" % (str(fo.name) if fo != null else "none"))
	ui.desk_opts_open = true; ui.render(); await frames()
	var options_done: Button = null
	for b in ui.page_box.find_children("*", "Button", true, false):
		if b.text == "Done": options_done = b
	snd.heard.clear()
	if options_done != null: options_done.pressed.emit()
	await frames()
	check(not ui.desk_opts_open and snd.heard == ["ui_confirm"], "Run Options Done plays only confirm (%s)" % str(snd.heard))
	UiScale.set_player(1.4); await frames()
	check(is_equal_approx(ui.k, 1.4), "campaign follows a UI scale setting change without a resize")
	UiScale.set_player(1.3); await frames()
	mus.queue_free()
	var back: Button = null
	for b in ui.page_box.find_children("*", "Button", true, false):
		if (b as Button).text == "Back": back = b
	snd.heard.clear()
	var found_back := back != null
	if found_back: back.pressed.emit()
	await frames()
	check(found_back and snd.heard.has("ui_cancel") and str(C.page["kind"]) == "title", "the setup page's Back plays the back cue and goes back (%s, %s)" % [str(snd.heard), str(C.page["kind"])])
	for pg in [["newRunScreen", "", "admiral", "title"], ["legacy", "", "legacy", "title"], ["help", "", "help", "title"]]:
		C.act(pg[0], pg[1]); await frames()
		var was := str(C.page["kind"])
		ui._unhandled_input(esc()); await frames()
		check(was == pg[2] and str(C.page["kind"]) == pg[3], "Esc on %s goes back to %s" % [pg[2], pg[3]])
	var tree_id := ""
	for id in C.ADMIRALS:
		if C.LINEAGE_TREES.has(id): tree_id = str(id); break
	C.act("legacy"); C.act("lineage", tree_id); await frames()
	var was_l := str(C.page["kind"])
	ui._unhandled_input(esc()); await frames()
	check(was_l == "lineage" and str(C.page["kind"]) == "legacy" and str(C.prog_tab) == "mastery", "Esc on Lineage goes back to Progression's mastery tab")
	# phase 5: Progression, Lineage and How to play on the kit frame
	var bad_pages := []
	for pg in [["legacy", "", "variants"], ["legacy", "", "legacy"], ["legacy", "", "mastery"], ["legacy", "", "favour"], ["legacy", "", "heat"], ["lineage", tree_id, ""], ["help", "", ""]]:
		C.act(pg[0], pg[1])
		if pg[2] != "": C.act("progTab", pg[2])
		await frames(3)
		var tag := str(pg[0]) + ":" + str(pg[2])
		var backs := 0
		for b in ui.page_box.find_children("*", "Button", true, false):
			if (b as Button).text == "Back": backs += 1
		var grids: Array = ui.page_box.find_children("*", "GridContainer", true, false)
		for g in grids:
			if not g.has_meta("card_w"): continue
			var ws := {}
			for cd in g.get_children(): ws[int(round((cd as Control).size.x))] = true
			if ws.size() > 1: bad_pages.append(tag + " card widths " + str(ws.keys()))
		for row in ui.page_box.find_children("*", "HFlowContainer", true, false):
			if row.get_children().any(func(child): return child is PanelContainer): bad_pages.append(tag + " still has a loose card flow")
		if backs != 1: bad_pages.append(tag + " has %d Back buttons" % backs)
	check(bad_pages.is_empty(), "Progression (each tab), Lineage and How to play: one Back in the fixed bar, card rows on the kit grid, one card width per grid (%s)" % str(bad_pages))
	await progression_scroll_checks(C, ui, tree_id)
	C.act("help"); await frames(3)
	var names := UI.HELP.filter(func(h): return str(h[0]) != "").map(func(h): return str(h[0]))
	var named := names.size(); var links := 0
	for b in ui.page_box.find_children("*", "Button", true, false):
		if names.has((b as Button).text): links += 1
	check(links >= named, "How to play has an index link for each of its %d sections (%d links)" % [named, links])
	var runs0 := float(C.META["stats"]["runs"]); var adm0 := str(C.picked_admiral); var fac0 := str(C.picked_faction)
	C.act("newRunScreen"); C.act("startRun"); await frames()
	var was_a := str(C.page["kind"])
	var roll = func(): return JSON.stringify({"pat": C.RUN["patrons"], "relics": C.RUN["relics"], "foes": C.RUN["foes"], "map": C.RUN["map"], "offer": C.W["aspOffer"]}, "", true)
	var roll1: String = roll.call()
	ui._unhandled_input(esc()); await frames()
	check(was_a == "aspect" and str(C.page["kind"]) == "admiral" and C.RUN == null and C.SAVED_RUN == null and float(C.META["stats"]["runs"]) == runs0
		and str(C.picked_admiral) == adm0 and str(C.picked_faction) == fac0,
		"Esc on the flagship page goes Back to the desk: the unplayed run, its save and its count are gone, the picks kept")
	C.act("pickFaction", "hullbreakers"); C.act("pickFaction", fac0); await frames()
	C.act("startRun"); await frames(3)
	check(roll.call() == roll1 and float(C.META["stats"]["runs"]) == runs0 + 1.0,
		"Back then Launch is no reroll: same patrons, founder relic, foes, map and aspect offer, and the run counted once")
	var go: Button = ui.page_box.find_child("LaunchButton", true, false)
	check(go != null and go.disabled and ui._aspect_cards.size() >= 3, "the flagship page opens with Launch waiting for an aspect pick (%d offers)" % ui._aspect_cards.size())
	var pick_id: String = ui._aspect_cards[1][1] if ui._aspect_cards.size() > 1 else ""
	var hit: Button = null
	if ui._aspect_cards.size() > 1:
		for b in (ui._aspect_cards[1][0] as Node).find_children("*", "Button", true, false): hit = b
	var found_hit := hit != null   # the button is freed by the re-render, so remember that it was there
	check(found_hit and hit.get_global_rect().is_equal_approx(ui._aspect_cards[1][0].get_global_rect())
		and hit.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND
		and hit.get_theme_stylebox("hover") is StyleBoxFlat, "refit hover and hit area cover the full card")
	var podium0 = ui.podium
	check(podium0 != null and podium0._vp != null and podium0.size.x > 0.0 and podium0.size.y > 0.0
		and (not found_hit or podium0.get_global_rect().end.x < hit.get_global_rect().position.x),
		"C37 live preview stays clear of the refit controls")
	if found_hit:
		hit.grab_focus()
		await press("ui_accept")
	await frames(3)
	go = ui.page_box.find_child("LaunchButton", true, false)
	# issue 1559 item 27: the pick keeps the live podium (its turning ship carries on; no reload, no snap to the start angle)
	check(podium0 != null and is_instance_valid(podium0) and ui.podium == podium0 and podium0.is_inside_tree() and ui.page_box.is_ancestor_of(podium0),
		"an aspect pick keeps the same flagship podium on the new render (item 27)")
	check(found_hit and go != null and not go.disabled and ui.aspect_pick == pick_id and go.text.ends_with(str(C.ASPECTS[pick_id]["n"])),
		"clicking an aspect card picks it and Launch names it (%s)" % (go.text if go != null else "no button"))
	var focused := root.gui_get_focus_owner()
	check(focused != null and ui._aspect_cards[1][0].is_ancestor_of(focused), "keyboard refit selection keeps focus on the chosen card")
	var bk: Button = null
	for b in ui.page_box.find_children("*", "Button", true, false):
		if (b as Button).text == "Back": bk = b
	check(bk != null, "the flagship page has a Back button")
	if go != null: go.pressed.emit()
	await frames(3)
	check(C.RUN != null and str(C.RUN.get("aspect")) == pick_id and str(C.page["kind"]) != "aspect", "Launch takes the picked aspect and starts the run (page %s)" % str(C.page["kind"]))
	await reward_checks(C, ui)
	await map_input_checks(C, ui, snd)
	await row_hover_checks(C, ui)
	await shipyard_and_prize_checks(C, ui)
	ui.queue_free(); UiScale.set_player(1.0)
	await frames()


func progression_scroll_checks(C, ui, tree_id: String) -> void:
	C.META["renown"] = 10000
	var playtest: bool = C.playtestAll()
	C.act("progTab", "variants"); await frames()
	if playtest:   # issue 4299 B9: playtest mode owns every variant, so nothing asks for renown
		check(ui.page_box.find_children("*", "Button", true, false).all(func(b): return b.get_meta("press_act", "") != "buyVariant"),
			"a variant playtest mode already opened is never for sale")
	C.set_playtest_all(false)
	C.act("progTab", "variants"); await frames()
	var buy = C.page["acts"].filter(func(a): return a[0] == "buyVariant" and a[2] == 1)[-1]
	var sc := ui.page_box.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
	var saved := set_scroll(sc)
	var button := action(ui.page_box, buy[0], buy[1]) as Button
	button.pressed.emit(); await frames(5)
	sc = ui.page_box.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
	check(C.META["variants"].get(buy[1], false) and scrolled(sc, saved), "buying a variant keeps Progression scroll")
	C.set_playtest_all(playtest)
	C.act("lineage", tree_id); await frames()
	sc = ui.page_box.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
	saved = set_scroll(sc)
	var choice = C.page["acts"].filter(func(a): return a[0] == "offerLineage" and a[2] == 1)[-1]
	var skill := action(ui.page_box, choice[0], choice[1])   # issue 4299: a skill card is picked, then the one button in the bar records it
	skill.grab_focus()
	await frames(2)
	saved = sc.scroll_vertical
	check(C.modal_d == null and skill.selected, "focusing a Lineage skill picks it and asks nothing yet")
	ui._page_pick.commit.pressed.emit(); await frames()
	var confirm := action(ui.modal_box, "confirmLineage", choice[1]) as Button
	confirm.pressed.emit(); await frames(5)
	sc = ui.page_box.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
	check(C.lineageBuild(tree_id)["picks"].size() == 1 and scrolled(sc, saved), "confirming a Lineage pick keeps the underlying scroll (%d to %d)" % [saved, sc.scroll_vertical])


func reward_checks(C, ui) -> void:
	C.close_modal()
	C.W["relicChoice"] = ["compass"]
	C.RUN["reward"] = {"stage": "pick", "kind": "battle"}
	var inventory := int(C.RUN["inventory"].size())
	C.W["modOffer"] = ["prow"]
	C.show_modal("mod", {"opts": ["prow"]}, [["takeMod", "prow", 1]])
	await frames()
	var keep: Button = ui.modal_box.find_child("KeepRefit", true, false)   # issue 4299: one Fit and Keep pair, pressed with a real click
	for down in [true, false]:
		var click := InputEventMouseButton.new(); click.button_index = MOUSE_BUTTON_LEFT
		click.position = keep.get_global_rect().get_center(); click.global_position = click.position; click.pressed = down
		root.push_input(click, true)
	var stale_key := InputEventKey.new(); stale_key.keycode = KEY_1; stale_key.pressed = true
	ui._unhandled_input(stale_key)
	check(C.modal_d != null and C.modal_d["kind"] == "relic" and C.W["relicChoice"] == ["compass"],
		"a key from the old modal cannot spend the next offer before it is shown")
	C.RUN["reward"] = {"stage": "pick", "kind": "battle"}
	C.W["relicChoice"] = ["compass"]
	C.act("takeMod", "prow")
	check(C.RUN["inventory"].size() == inventory + 1 and C.W.get("modOffer") == null, "refit reward is consumed once across rapid repeat dispatch")
	var boon_id := str(C.BOONS.keys()[0])
	var boons := int(C.or_(C.RUN.get("boons"), []).size())
	C.W["boonOffer"] = [{"id": boon_id, "r": 0}]
	C.show_modal("boon", {}, [["takeBoon", "0", 1]])
	C.act("takeBoon", "0"); C.act("takeBoon", "0")
	check(C.RUN["boons"].size() == boons + 1 and C.W.get("boonOffer") == null, "protocol pick is consumed once")
	var credits := float(C.RUN["credits"])
	# Issue 4049 Package 2A cut the protocol decline: the retired action pays nothing
	C.act("boonDecline")
	check(float(C.RUN["credits"]) == credits, "the retired protocol decline pays nothing")
	credits = float(C.RUN["credits"])
	C.show_event({"id": "choice_test", "o": [{"k": "collect", "r": {"cred": 25}}]})
	C.act("eventChoice", "0"); C.act("eventChoice", "0")
	check(float(C.RUN["credits"]) == credits + 25 and C.cur_event == null, "event credits pay once")
	C.RUN["reward"] = null


func map_input_checks(C, ui, snd: FakeSound) -> void:
	for edge in C.RUN["map"]["edges"]:
		C.RUN["pos"] = edge[0]
		if C.availableNodes().size() >= 2: break
	C.mapScreen(); await frames()
	check(ui._routes.size() >= 2, "map input fixture offers two routes")
	if ui._routes.size() < 2: return
	var first := str(ui._routes[0]["id"])
	var chosen := str(ui._routes[1]["id"])
	var real_chart: Control = ui.map3d
	var chart := TestChart.new()
	chart.ui = ui
	root.add_child(chart)
	chart.size = root.get_visible_rect().size
	ui.map3d = chart
	ui.picked = first
	chart.pointed = chosen
	var motion := InputEventMouseMotion.new()
	motion.position = Vector2(1400, 500)
	chart._gui_input(motion)
	check(ui.picked == first and chart._hot == chosen, "hover previews a map stop without picking it")
	var click := InputEventMouseButton.new(); click.button_index = MOUSE_BUTTON_LEFT; click.pressed = true
	click.position = motion.position
	snd.heard.clear()
	chart._gui_input(click)
	check(ui.picked == chosen and chart.flown == "" and snd.heard == ["ui_click"], "single map click picks with the click cue")
	click.double_click = true
	snd.heard.clear()
	chart._gui_input(click)
	check(chart.flown == chosen and snd.heard == ["ui_confirm"], "double-clicking a map stop flies the route with the confirm cue")
	chart.pointed = first
	chart._gui_input(motion)
	for code in [KEY_ENTER, KEY_SPACE]:
		chart.flown = ""
		var key := InputEventKey.new(); key.keycode = code; key.pressed = true
		chart._gui_input(key)
		check(chart.flown == chosen, "map key %s jumps only to the picked stop" % OS.get_keycode_string(code))
	var rail_button: Button = ui._rows[0]["btn"]
	rail_button.grab_focus()
	check(ui.picked == chosen and rail_button.get_theme_stylebox("normal") is StyleBoxTexture   # issue 3809 D2: the Tier 3 kit's order well, never flat
		and rail_button.get_theme_stylebox("hover") is StyleBoxTexture
		and rail_button.get_theme_stylebox("focus") is StyleBoxTexture, "route keyboard focus preserves the pick and shows a ring")
	chart.flown = ""
	for down in [true, false]:
		var space := InputEventKey.new(); space.keycode = KEY_SPACE; space.pressed = down
		root.push_input(space)
	# issue 3000 (Astra UX03): Space or Enter on a focused route row picks and jumps to that route, not the earlier pick
	check(chart.flown == first and ui.picked == first, "Space on a focused route jumps to the focused route (%s, wanted %s)" % [chart.flown, first])
	var real_acts: Array = ui._acts
	ui._acts = real_acts.duplicate(true)
	for offer in ui._acts:
		if offer[0] == "enterNode" and offer[1] == ui.picked: offer[2] = 0
	var disabled_jump: Button = ui._jump_button()
	check(disabled_jump.disabled and disabled_jump.mouse_default_cursor_shape == Control.CURSOR_ARROW
		and ui._jump_lbl.get_theme_color("font_color") == GS.TEXT3, "disabled Jump uses muted ink and the arrow cursor")
	disabled_jump.free()
	ui._acts = real_acts
	ui.map3d = real_chart
	chart.queue_free()
	await frames()


func hover_card(node: Node) -> Rect2:
	for child in node.get_children(true):
		if child is Control and child.name == "RowHoverCard" and child.is_visible_in_tree():
			return (child as Control).get_global_rect()
		if child is PopupPanel and child.visible:
			return Rect2(child.position, child.size)
		var nested := hover_card(child)
		if nested.has_area(): return nested
	return Rect2()


func move_pointer(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	root.push_input(motion)


func check_row_hover(row: Control, column: Control, label: String) -> void:
	move_pointer(row.get_global_rect().get_center())
	var delay := float(ProjectSettings.get_setting("gui/timers/tooltip_delay_sec", 0.5))
	await create_timer(delay + 0.1).timeout
	await frames(2)
	var card := hover_card(root)
	check(card.has_area() and root.get_visible_rect().encloses(card), "%s hover card fits the viewport (%s)" % [label, card])
	check(card.has_area() and not card.intersects(row.get_global_rect()) and not card.intersects(column.get_global_rect()),
		"%s hover card clears the hovered row and its column" % label)
	var bounds := root.get_visible_rect()
	var leave_y := bounds.end.y - 2.0 if row.get_global_rect().get_center().y < bounds.get_center().y else 2.0
	move_pointer(Vector2(2, leave_y))
	await frames()
	check(not hover_card(root).has_area(), "%s hover card clears when the pointer leaves" % label)


func row_hover_checks(C, ui) -> void:
	var route_index: int = ui._routes.find_custom(func(r): return r["id"] != ui.picked and not ui._detail_text(r).is_empty())
	check(route_index >= 0, "M1 has an unselected route with hover details")
	if route_index >= 0:
		var picked: String = ui.picked
		var sheet: Control = ui.page_box.find_child("OrdersSheet", true, false)
		var bar: Control = ui.page_box.find_child("MapStatusBar", true, false)
		check(bar != null and sheet.get_global_rect().position.y > bar.get_global_rect().end.y, "M1 route column starts below the status bar")
		await check_row_hover(ui._rows[route_index]["btn"], sheet, "M1 route")
		check(ui.picked == picked, "M1 hovering a route keeps the selected stop")
	C.act("fleetScreen"); await frames()
	var manifest = ui.fleet_manifest
	check(is_instance_valid(manifest) and manifest.rows.size() > 1, "F1 has adjacent fleet rows")
	if is_instance_valid(manifest) and manifest.rows.size() > 1:
		var selected: String = manifest.state["uid"]
		var other: Dictionary = manifest.rows.filter(func(row): return row["ship"]["uid"] != selected)[0]
		await check_row_hover(other["button"], manifest.manifest_scroll, "F1 ship")
		check(manifest.state["uid"] == selected, "F1 hovering a ship keeps the selected ship")
	var layer := CanvasLayer.new()
	layer.layer = 50
	root.add_child(layer)
	var host := Control.new()
	host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(host)
	var row := Button.new()
	host.add_child(row)
	var hover := RowHover.new()
	hover.column = row
	host.add_child(hover)
	row.tooltip_text = "Route or ship details\nA second line of text"
	hover.watch(row)
	var viewport := root.get_visible_rect().size
	for edge in ["top", "right", "bottom", "left"]:
		match edge:
			"top":
				row.position = Vector2.ZERO
				row.size = Vector2(viewport.x, 50)
			"right":
				row.position = Vector2(viewport.x - 180, viewport.y / 2)
				row.size = Vector2(180, 50)
			"bottom":
				row.position = Vector2(0, viewport.y - 50)
				row.size = Vector2(viewport.x, 50)
			"left":
				row.position = Vector2(0, viewport.y / 2)
				row.size = Vector2(180, 50)
		await check_row_hover(row, row, "M1/F1 %s edge" % edge)
	layer.queue_free()
	await frames()


func shipyard_and_prize_checks(C, ui) -> void:
	var rules = SYTheme.new().rules()
	check(rules != null and is_same(rules, SYTheme.new().rules()), "fresh Shipyard themes share loaded rules")
	C.RUN["credits"] = 10000
	for i in 12: C.RUN["fleet"].append(C.newShip(C.RUN["fleet"][0]["tpl"]))
	C.shipyardScreen({"id": "input_yard", "stock": {"hulls": [], "mods": ["prow", "spill", "cogitator", "prow", "spill", "cogitator", "prow"], "sold": [], "cap": []}})
	await frames()
	for tb in ui.page_box.find_children("*", "Button", true, false):
		if tb.get_meta("yard_tab", "") == "market":
			tb.pressed.emit(); await frames(); break
	var yard := ui.page_box.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
	var saved := set_scroll(yard)
	var buy := action(ui.page_box, "buyMod", "0") as Button
	buy.pressed.emit(); await frames(5)
	yard = ui.page_box.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
	check(C.yard_node["stock"]["sold"].has(0) and scrolled(yard, saved), "buying a refit keeps Shipyard scroll")


func showcase_checks() -> void:
	var M = load("res://main/main.gd")
	var facs: Array = M.showcase_factions()
	var seen := {}
	for i in facs.size(): seen[M.next_showcase_fac()] = true
	check(facs.size() == 5 and not facs.has("sunward") and seen.size() == 5, "the title battle cycles the enemy through the five other factions with built ships (%s)" % str(facs))


func music_checks() -> void:
	var mp = load("res://music/music_player.gd").new()
	root.add_child(mp)
	for f in ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]:
		var stem := FactionIds.stem(f)
		var pairs: Array = mp._normalize_pairs(mp._stem_pairs.get(stem))
		var id: String = mp.faction_preview_id(f)
		check(not pairs.is_empty() and pairs[0].size() == 2 and id == pairs[0][1] and mp.faction_preview_id(stem) == id,
			"%s previews its full mix (%s), by game id and by old id %s" % [f, id, stem])
		mp._stem_pairs.erase(stem)
		check(mp.faction_preview_id(f) == "fac_" + stem and mp.faction_preview_id(stem) == "fac_" + stem,
			"%s keeps its legacy preview without a pair, by game id and by old id" % f)
	check(mp.faction_preview_id("nobody") == "", "an unknown faction has no preview (the title music stays)")
	var HostScript = load("res://main/campaign_host.gd")
	if HostScript != null:
		check(HostScript.music_key("map", {"sector": 2}, null) == "map:2", "campaign_host maps sector map to map:2")
		check(HostScript.music_key("shipyard", {"sector": 2}, null) == "yard:2", "campaign_host maps shipyard page to yard:2")
		check(HostScript.music_key("drydock", {"sector": 2}, null) == "yard:2", "Dry Dock uses the Shipyard track")
		check(HostScript.music_key("map", {"sector": 2}, {"kind": "repair_stop"}) == "yard:2", "campaign_host maps drydock modal to yard:2")
		check(HostScript.music_key("map", {"sector": 2}, {"kind": "fleet"}) == "map:2", "leaving Dry Dock restores the sector map key")
		check(HostScript.music_key("end", {"sector": 2}, {"kind": "repair_stop"}) == "end", "run end overrides a lingering Dry Dock modal")
		check(HostScript.music_key("end", null, null) == "end", "campaign_host maps run-end screen to end")
		check(HostScript.music_key("title", null, null) == "title", "campaign_host maps title page to title")
	mp.queue_free()
