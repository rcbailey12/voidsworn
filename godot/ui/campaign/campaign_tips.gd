extends Node
# Shared teaching cards and profile preferences. The battle and campaign use one file and one off switch.
const HUD_SCRIPT := "res://ui/battle/hud.gd"   # issue 1518: loaded when a tip is shown, so the title's Settings (is_off) loads no battle HUD
const OPTS := "user://battle_opts.json"
const ACTION_IDS := ["select", "target", "fired", "close"]
# Issue 5392 (Wave A, Tech #1/#8/#9): self-evident screens wait for player hesitation while pulsing primary actions first.
# Hazard and rule cards (such as c_clock and c_loss) remain immediate.
const SELF_EVIDENT_IDS := ["c_map", "c_reward", "c_shipyard"]
const HESITATION_PULSE_S := 3.0
const HESITATION_DELAY_S := 16.0   # 15.0 to 20.0 s hesitation fallback window
const PULSE_HZ := 0.5              # slow 2.0 s breath period (under WCAG 2.3.1 3 Hz limit)
const PULSE_CALM_STRENGTH := 0.45  # steady cue under Reduce Motion or Reduce Flashing
const PULSE_EMBER := Color(1.0, 0.541, 0.227, 1.0)
const CARDS := [
	["c_map", "The sector map", "Pick a route, then jump. Point at a stop to see the way on."],
	["c_clock", "The Hunter clock", "Each win moves the Hunter clock. A filled diamond is a sure meeting. A hollow one is possible."],
	["c_reward", "Rewards", "Winning pays credits and can offer protocols or refits. Choose one wreck for scrap or a refit."],
	["c_shipyard", "Repair and refit", "Credits repair hulls, upgrade ships and buy new ones. Refits move freely between your ships and the hold."],
	["c_loss", "The next run", "Renown, core progress and your admiral's lessons carry over. Your ships and credits do not."],
]

# Issue 4012 (R177 Say Less): the cards keep the decision; the longer words they carried live on the map's hovers (the NEXT
# JUMP heading, the Hunter strip's clock and the look-ahead's Hunter line). Nothing is deleted from the game.
const MAP_MORE := "Pick a stop on a connected lane and work toward the flagship. At least one route leads to a harder, better-paying elite fight. You cannot visit every stop. Find the full controls in Map key."
const CLOCK_MORE := "Winning fights and some choices fill the Hunter clock. A full clock can bring your one meeting for this sector forward. It does not add another meeting."

static func cards_for(chorus: bool) -> Array:
	if not chorus: return CARDS
	var cards := []
	for card in CARDS:
		match card[0]:
			"c_reward": cards.append([card[0], "Rewards", "Victories yield biomass, protocols and refits. Choose a wreck for biomass or a refit."])
			"c_shipyard": cards.append([card[0], "Growth Cradle", "Biomass regrows carapace, upgrades bio-ships and grows new ones. Grafts move freely between bio-ships and the hold."])
			"c_loss": cards.append([card[0], card[1], "Renown, core progress and your admiral's lessons carry over. Your bio-ships and biomass do not."])
			_: cards.append(card)
	return cards

var C
var hud: CanvasLayer
var current := ""
var screen := ""
var shown_on_screen := false
var disabled := false
var covered := false        # a slide-over is open over the page: the card waits out of sight
var shipyard_dock: Control
var clock_shown := Callable()   # issue 4565 (3A #2): the campaign page's "is the Hunter strip on screen?"; unset where no page is bound
var legend_rect := Callable()   # issue 4565: where the map legend is, an empty rect when there is none
var hesitation_delay := HESITATION_DELAY_S
var hesitation_pulse_at := HESITATION_PULSE_S
var hesitation_enabled := false   # explicit opt-in for headless checks; auto-on for live persistent campaigns
var calm_pulse_override := false  # test hook for Reduce Motion / Reduce Flashing
var pending_id := ""
var hesitation_t := 0.0
var pulse_id := ""
var pulse_strength := 0.0
var _pulse_layer: CanvasLayer
var _pulse_panel: Panel
var _pulse_box: StyleBoxFlat

static var _opts: Dictionary = {}   # not GPU: plain JSON option values and flags
static var _opts_loaded := false
static var _opts_migrate := false

static func _read_opts() -> Dictionary:
	if not _opts_loaded:
		var json := JSON.new()
		if FileAccess.file_exists(OPTS) and json.parse(FileAccess.get_file_as_string(OPTS)) == OK and json.data is Dictionary:
			_opts = json.data
		if not (_opts.get("tips") is Dictionary): _opts["tips"] = {}
		var tips: Dictionary = _opts["tips"]
		_opts_migrate = tips.get("start") != true or tips.get("turns") != true
		tips["start"] = true
		tips["turns"] = true
		_opts_loaded = true
	return _opts

static func load_opts() -> Dictionary:
	return _read_opts().duplicate(true)

# Issue 4407: what the battle draws over the board, one saved switch each, and how much floating combat text it shows.
# All on and "compact" is how the board looked before the switches existed, so an old profile sees no change.
const OVERLAY_DEFAULTS := {"ov_ship_rings": true, "ov_zones": true, "ov_terrain": true, "ov_grid": true, "ov_plates": true, "float_text_mode": "compact"}
const FLOAT_TEXT_MODES := ["compact", "numbers", "off"]

# The six overlay choices out of a saved profile. A missing key, a wrong type or an unknown mode reads as its default.
static func overlay_opts(saved: Dictionary) -> Dictionary:
	var out := OVERLAY_DEFAULTS.duplicate()
	for key in out:
		var v = saved.get(key)
		if key == "float_text_mode":
			if v is String and v in FLOAT_TEXT_MODES: out[key] = v
		elif v is bool:
			out[key] = v
	return out

static func load_overlays() -> Dictionary:
	return overlay_opts(_read_opts())

static func save_opts(patch: Dictionary) -> void:
	var o := load_opts()
	for key in patch:
		if key == "tips": o["tips"].merge(patch[key], true)
		else: o[key] = patch[key]
	if not _opts_migrate and o == _opts:
		return
	var tmp := "%s.%d.%d.tmp" % [OPTS, OS.get_process_id(), Time.get_ticks_usec()]
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	var written := f.store_string(JSON.stringify(o))
	f.flush()
	f.close()
	# Never remove the live profile first. A failed replace leaves the old file and cache in place.
	if written and DirAccess.rename_absolute(tmp, OPTS) == OK:
		_opts = o.duplicate(true)
		_opts_migrate = false
	else:
		DirAccess.remove_absolute(tmp)

static func is_off() -> bool:
	return bool(_read_opts().get("tipsOff", false))

static func set_off(off: bool) -> void:
	save_opts({"tipsOff": off})

func bind(campaign) -> void:
	C = campaign
	var a := OS.get_cmdline_user_args()
	for key in ["--no-tips", "--shots", "--ui-shots", "--f1-trace", "--bot", "--bot-runs", "shots", "mapshots", "bot"]:
		if key in a: disabled = true
	save_opts({}) # Retire start and turns for new and existing profiles, preserving every other preference.

static func is_self_evident(id: String) -> bool:
	return id in SELF_EVIDENT_IDS

func _uses_hesitation(id: String) -> bool:
	if id not in SELF_EVIDENT_IDS or hesitation_delay <= 0.0:
		return false
	if hesitation_enabled:
		return true
	return C != null and bool(C.get("persist_on")) and not bool(C.get("fixed_clock")) and is_inside_tree() and is_processing()

func _calm_pulse() -> bool:
	if calm_pulse_override:
		return true
	var tree := get_tree()
	var main: Node = tree.current_scene if tree != null else null
	if main != null and "settings" in main and main.settings is Dictionary:
		return bool(main.settings.get("reduce_motion", false)) or bool(main.settings.get("reduce_flashing", false))
	return false

func _eligible(id: String, clock_pair := false) -> bool:
	if id == "c_clock" and (C == null or C.RUN == null or int(C.RUN.get("stats", {}).get("battles", 0)) < 1): return false
	if id == "c_clock" and clock_shown.is_valid() and not clock_shown.call(): return false   # never teach a clock that is not on screen
	if disabled or is_off() or current != "" or (shown_on_screen and not clock_pair): return false
	if _read_opts()["tips"].has(id): return false
	for t in CARDS:
		if t[0] == id: return true
	return false

func _exit_tree() -> void:
	_free_pulse()

func _process(delta: float) -> void:
	if pending_id != "":
		step_hesitation(clampf(delta / maxf(Engine.time_scale, 0.001), 0.0, 0.1))

func _input(event: InputEvent) -> void:
	if pending_id == "":
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		note_player_action()
	elif event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		note_player_action()

func _reset_pulse() -> void:
	pulse_id = ""
	pulse_strength = 0.0
	_hide_pulse()

func note_player_action() -> void:
	if pending_id == "": return
	hesitation_t = 0.0
	_reset_pulse()

func _clear_hesitation() -> void:
	pending_id = ""
	hesitation_t = 0.0
	_reset_pulse()

func step_hesitation(dt: float) -> void:
	if pending_id == "" or disabled or is_off() or current != "" or shown_on_screen:
		_clear_hesitation(); return
	var parent_ui := get_parent()
	if covered or not _eligible(pending_id) or (parent_ui is CanvasLayer and not (parent_ui as CanvasLayer).visible):
		_reset_pulse(); return
	hesitation_t += maxf(dt, 0.0)
	if hesitation_t >= hesitation_delay:
		var id := pending_id
		_clear_hesitation()
		try_show(id)
		return
	if hesitation_t >= hesitation_pulse_at:
		pulse_id = pending_id
		var elapsed := hesitation_t - hesitation_pulse_at
		pulse_strength = PULSE_CALM_STRENGTH if _calm_pulse() else (0.25 + 0.75 * (0.5 - 0.5 * cos(elapsed * TAU * PULSE_HZ)))
		_update_pulse_visual()
	else:
		_reset_pulse()

func _visible_buttons(root_node: Node) -> Array[Button]:
	var out: Array[Button] = []
	if root_node == null or not is_instance_valid(root_node): return out
	for child in root_node.find_children("*", "Button", true, false):
		var btn := child as Button
		if btn != null and not btn.is_queued_for_deletion() and btn.is_visible_in_tree() and not btn.disabled and btn.get_global_rect().has_area():
			out.append(btn)
	return out

func _visible_meta_control(root_node: Node, key: String, val: Variant = null) -> Control:
	if root_node == null or not is_instance_valid(root_node): return null
	for child in root_node.find_children("*", "Control", true, false):
		var ctrl := child as Control
		if ctrl == null or ctrl.is_queued_for_deletion() or not ctrl.is_visible_in_tree() or not ctrl.get_global_rect().has_area():
			continue
		if (ctrl is BaseButton and (ctrl as BaseButton).disabled) or ("disabled" in ctrl and bool(ctrl.get("disabled"))):
			continue
		if ctrl.has_meta(key) and (val == null or ctrl.get_meta(key, null) == val):
			return ctrl
	return null

func _button_by_meta(buttons: Array[Button], key: String, val: Variant = null) -> Button:
	for btn in buttons:
		if btn.has_meta(key) and (val == null or btn.get_meta(key, null) == val): return btn
	return null

func _pulse_target(id: String) -> Control:
	var host := get_parent()
	if host == null or not is_instance_valid(host): return null
	var page_box: Node = host.get("page_box") if "page_box" in host else null
	var modal_box: Node = host.get("modal_box") if "modal_box" in host else null
	match id:
		"c_map":
			if page_box != null and is_instance_valid(page_box):
				var jump := page_box.find_child("JumpAction", true, false) as Button
				if jump != null and not jump.is_queued_for_deletion() and jump.is_visible_in_tree() and not jump.disabled and jump.get_global_rect().has_area():
					return jump
				var route_btns := _visible_buttons(page_box.find_child("RouteBlock", true, false))
				if not route_btns.is_empty(): return route_btns[0]
		"c_reward":
			for meta_key in ["commit", "finish", "salvage_pick", "wreck", "press_act"]:
				var hit := _visible_meta_control(modal_box, meta_key)
				if hit != null: return hit
			if modal_box != null and is_instance_valid(modal_box):
				for btn_name in ["ChangeSalvage", "PreviewRefit"]:
					var sb := modal_box.find_child(btn_name, true, false) as Button
					if sb != null and not sb.is_queued_for_deletion() and sb.is_visible_in_tree() and not sb.disabled and sb.get_global_rect().has_area():
						return sb
		"c_shipyard":
			var btns := _visible_buttons(page_box)
			for act in ["repairAll", "repair", "upgradeMk", "fitMod", "buyMod", "buyHull", "yardFleet", "leaveYard"]:
				var hit := _button_by_meta(btns, "press_act", act)
				if hit != null: return hit
			for word in ["repair", "regrow", "refit", "leave"]:
				for btn in btns:
					if not btn.has_meta("yard_tab") and btn.text.to_lower().contains(word): return btn
			for btn in btns:
				if not btn.has_meta("yard_tab") and btn.get_meta("press_act", "") != "sellShip": return btn
	return null

func _hide_pulse() -> void:
	if is_instance_valid(_pulse_panel):
		_pulse_panel.visible = false

func _free_pulse() -> void:
	if is_instance_valid(_pulse_layer):
		_pulse_layer.queue_free()
	_pulse_layer = null
	_pulse_panel = null
	_pulse_box = null

func _update_pulse_visual() -> void:
	if pulse_id == "" or pulse_strength <= 0.0 or not is_inside_tree():
		_hide_pulse()
		return
	var target := _pulse_target(pulse_id)
	if target == null or not is_instance_valid(target):
		_hide_pulse()
		return
	var rect := target.get_global_rect()
	if not rect.has_area():
		_hide_pulse()
		return
	if not is_instance_valid(_pulse_layer):
		_pulse_layer = CanvasLayer.new()
		_pulse_layer.name = "TipPulseLayer"
		_pulse_layer.layer = 29
		add_child(_pulse_layer)
	if not is_instance_valid(_pulse_panel):
		_pulse_panel = Panel.new()
		_pulse_panel.name = "TipHesitationPulse"
		_pulse_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_pulse_box = StyleBoxFlat.new()
		_pulse_box.bg_color = Color(0.0, 0.0, 0.0, 0.0)
		_pulse_box.draw_center = false
		_pulse_box.set_border_width_all(2)
		_pulse_box.set_corner_radius_all(3)
		_pulse_panel.add_theme_stylebox_override("panel", _pulse_box)
		_pulse_layer.add_child(_pulse_panel)
	_pulse_box.border_color = Color(PULSE_EMBER.r, PULSE_EMBER.g, PULSE_EMBER.b, 0.78 * pulse_strength)
	var padded := rect.grow(2.0)
	_pulse_panel.position = padded.position.round()
	_pulse_panel.size = padded.size.round()
	_pulse_panel.visible = true

func open_screen(key: String, ids: Array) -> void:
	if key != screen:
		if current != "": _dismiss("screen_left", false)
		_clear_hesitation()
		screen = key
		shown_on_screen = false
	if disabled or is_off() or shown_on_screen: return
	# Hazard and rule cards (such as c_clock) show immediately; self-evident cards wait for hesitation in live play.
	var first_delayed := ""
	for raw_id in ids:
		var id := str(raw_id)
		if not _eligible(id): continue
		if _uses_hesitation(id):
			if first_delayed == "": first_delayed = id
			continue
		_clear_hesitation()
		if try_show(id): return
	if first_delayed != "" and pending_id != first_delayed:
		pending_id = first_delayed
		hesitation_t = 0.0
		_reset_pulse()

func try_show(id: String, clock_pair := false) -> bool:
	if not _eligible(id, clock_pair): return false
	for t in cards_for(C != null and C._is_chorus()):
		if t[0] != id: continue
		if pending_id == id: _clear_hesitation()
		if hud == null:
			hud = load(HUD_SCRIPT).new()
			add_child(hud)
			hud.layer = 30
			hud.set_process(false)
			hud.action.connect(_action)
			get_viewport().size_changed.connect(_resize)
		current = id
		shown_on_screen = true
		hud.show_tipcard(t[0], t[1], t[2])
		_card_only()
		_log("show", id)
		return true
	return false

# Issue 4565 (M4): the first jump is what the map card teaches, so it counts as read, "Got it" or not.
func map_learned() -> void:
	if pending_id == "c_map": _clear_hesitation()
	if disabled or is_off() or _read_opts()["tips"].has("c_map"): return
	if current == "c_map": _dismiss("jumped", true)
	else: save_opts({"tips": {"c_map": true}})

func _card_only() -> void:
	for child in hud.root.get_children():
		if child is CanvasItem: child.visible = child == hud.tipcard
	if hud.tipcard != null:
		hud.tipcard.hide()
		_refresh_placement()

func set_context(is_covered: bool, dock: Control = null) -> void:
	covered = is_covered
	shipyard_dock = dock
	if covered: _hide_pulse()
	if hud != null and hud.tipcard != null: _refresh_placement()

func _refresh_placement() -> void:
	if current == "c_shipyard" and is_instance_valid(shipyard_dock):
		# Move the live card before the previous shipyard render is freed.
		place_card()
	else:
		_place_later(hud.tipcard)

# The page under the card gets its layout a frame or two after it is built, so the card is placed then.
func _place_later(card: Control) -> void:
	for i in 2: await get_tree().process_frame
	if hud == null or not is_instance_valid(card) or card != hud.tipcard: return
	place_card()

# The shipyard's scroll layout owns its card. Other pages keep the top-right overlay.
func place_card() -> void:
	var card: Control = hud.tipcard if hud != null else null
	if card == null or not is_instance_valid(card): return
	card.set_anchors_preset(Control.PRESET_TOP_LEFT, true)
	if current == "c_shipyard" and is_instance_valid(shipyard_dock):
		if card.get_parent() != shipyard_dock:
			card.theme = hud.root.theme
			card.reparent(shipyard_dock, false)
		shipyard_dock.visible = not covered
		card.visible = not covered
		return
	card.reset_size()
	var vs := get_viewport().get_visible_rect().size
	var margin := float(hud.s(24))
	var x := vs.x - margin - card.size.x
	var y := float(hud.s(90))
	var legend: Rect2 = legend_rect.call() if legend_rect.is_valid() else Rect2()
	if legend.has_area() and legend.end.x > x: y = maxf(y, legend.end.y + hud.s(12))   # a narrow window's legend runs under the card
	y = clampf(y, 0.0, maxf(0.0, vs.y - card.size.y - margin))
	card.position = Vector2(x, y).round()
	card.visible = not covered

func _resize() -> void:
	if hud == null: return
	# The HUD frees its old root when it rebuilds. Include its docked card in that cleanup.
	if hud.tipcard != null and hud.tipcard.get_parent() != hud.root:
		hud.tipcard.reparent(hud.root, false)
	hud._rebuild()
	_card_only()

func _log(kind: String, id: String, why := "") -> void:
	if C != null:
		C.tel("teaching_tip", {"k": kind, "id": id, "screen": screen, "why": why})
		C.persist_save()

func _dismiss(why: String, retire: bool) -> void:
	var id := current
	if id == "": return
	_log("dismiss", id, why)
	if retire: save_opts({"tips": {id: true}})
	current = ""
	if is_instance_valid(shipyard_dock): shipyard_dock.hide()
	hud.hide_tipcard()

func _action(name: String, _arg) -> void:
	if name == "tip_off":
		_clear_hesitation()
		_dismiss("off", false)
		set_off(true)
		if C != null: C.set_teaching_tips(false)
	elif name == "tip_ok":
		var id := current
		_dismiss("got_it", true)
		if id == "c_map" and screen.begins_with("map|"): try_show("c_clock", true)

func toggle() -> void:
	set_off(not is_off())
	if C != null: C.set_teaching_tips(not disabled and not is_off())
	if is_off():
		_clear_hesitation()
		_dismiss("off", false)
