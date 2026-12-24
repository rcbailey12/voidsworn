extends RefCounted
# Issue 1454 KEY-1: canonical InputMap keybindings, validation, conflict swapping and formatting.
# Pure data and InputMap helpers (no GPU resources).
# Escape stays fixed for Back, Cancel and Pause so the player can never lock themselves out.
# Space is the smart key (issue 4320): it confirms what is planned, else ends the ship. It is no action's own key by
# default, so it works beside the Confirm and End ship keys until the player binds it to something else.

const ACTION_PREFIX := "vs_"

# [group_title, column_index, [[action_id, label, default_key], ...]]
# Column 0: Planning & orders (10) + Weapons (6) = 16 rows.
# Column 1: Camera (12) + Tactical overlays (5) = 17 rows.
const GROUPS := [
	["Planning and orders", 0, [
		[&"vs_confirm", "Confirm plan / fire", KEY_ENTER],
		[&"vs_end_ship", "End ship / turn", KEY_G],
		[&"vs_next_ship", "Next ready ship", KEY_TAB],
		[&"vs_undo", "Undo step / move", KEY_BACKSPACE],
		[&"vs_turn_left", "Turn left", KEY_Q],
		[&"vs_turn_right", "Turn right", KEY_E],
		[&"vs_brace", "Brace", KEY_B],
		[&"vs_ability", "Ship ability", KEY_H],
		[&"vs_ram", "Ram", KEY_X],
		[&"vs_command", "Admiral Command", KEY_C],
	]],
	["Weapons", 0, [
		[&"vs_weapon_1", "Weapon 1", KEY_1],
		[&"vs_weapon_2", "Weapon 2", KEY_2],
		[&"vs_weapon_3", "Weapon 3", KEY_3],
		[&"vs_weapon_4", "Weapon 4", KEY_4],
		[&"vs_weapon_5", "Weapon 5", KEY_5],
		[&"vs_weapon_6", "Weapon 6", KEY_6],
	]],
	["Camera", 1, [
		[&"vs_cam_up", "Pan up", KEY_W],
		[&"vs_cam_down", "Pan down", KEY_S],
		[&"vs_cam_left", "Pan left", KEY_A],
		[&"vs_cam_right", "Pan right", KEY_D],
		[&"vs_cam_orbit_left", "Orbit left", KEY_BRACKETLEFT],
		[&"vs_cam_orbit_right", "Orbit right", KEY_BRACKETRIGHT],
		[&"vs_cam_zoom_in", "Zoom in", KEY_EQUAL],
		[&"vs_cam_zoom_out", "Zoom out", KEY_MINUS],
		[&"vs_cam_topdown", "Top-down view", KEY_T],
		[&"vs_cam_focus", "Focus selected ship", KEY_F],
		[&"vs_cam_reset", "Reset camera", KEY_HOME],
		[&"vs_cam_skip", "Skip cut-in / follow", KEY_K],
	]],
	["Tactical overlays", 1, [
		[&"vs_threat_map", "Threat map", KEY_R],
		[&"vs_firing_arcs", "Firing arcs", KEY_V],
		[&"vs_tactical_grid", "Tactical grid", KEY_Z],
		[&"vs_battle_log", "Battle log", KEY_L],
		[&"vs_cinematic_mode", "Cinematic view", KEY_U],
	]],
]

const CAMERA_CONTINUOUS_ACTIONS := [
	&"vs_cam_up",
	&"vs_cam_down",
	&"vs_cam_left",
	&"vs_cam_right",
	&"vs_cam_orbit_left",
	&"vs_cam_orbit_right",
	&"vs_cam_zoom_in",
	&"vs_cam_zoom_out",
]

const WEAPON_ACTIONS := [
	&"vs_weapon_1",
	&"vs_weapon_2",
	&"vs_weapon_3",
	&"vs_weapon_4",
	&"vs_weapon_5",
	&"vs_weapon_6",
]

const BATTLE_ORDER_ACTIONS := [
	&"vs_confirm",
	&"vs_end_ship",
	&"vs_next_ship",
	&"vs_undo",
	&"vs_turn_left",
	&"vs_turn_right",
	&"vs_brace",
	&"vs_ability",
	&"vs_ram",
	&"vs_command",
	&"vs_weapon_1",
	&"vs_weapon_2",
	&"vs_weapon_3",
	&"vs_weapon_4",
	&"vs_weapon_5",
	&"vs_weapon_6",
	&"vs_cam_topdown",
	&"vs_cam_focus",
	&"vs_cam_reset",
	&"vs_cam_skip",
	&"vs_threat_map",
	&"vs_firing_arcs",
	&"vs_tactical_grid",
	&"vs_battle_log",
	&"vs_cinematic_mode",
]

const SMART_KEY := KEY_SPACE
const SMART_OWNERS := [&"", &"vs_confirm", &"vs_end_ship"]   # Space stays smart while one of these (or nothing) holds it

# Outside battle Enter (either one) and Space all confirm (issue 4320). These are fixed, as the menus' keys are.
const MENU_CONFIRM_KEYS := [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]

const RESERVED_KEYS := [
	KEY_NONE,
	KEY_UNKNOWN,
	KEY_ESCAPE,
	KEY_F9,   # reserved for global F9 Playtest Note Box (issue 4121)
	KEY_SHIFT,
	KEY_CTRL,
	KEY_ALT,
	KEY_META,
	KEY_CAPSLOCK,
	KEY_NUMLOCK,
	KEY_SCROLLLOCK,
	KEY_PRINT,
	KEY_SYSREQ,
	KEY_PAUSE,
	KEY_MENU,
	KEY_HYPER,
	KEY_HELP,
]

const EXTRA_ALLOWED_KEYS := [
	KEY_SPACE,
	KEY_TAB,
	KEY_BACKSPACE,
	KEY_ENTER,
	KEY_MINUS,
	KEY_EQUAL,
	KEY_BRACKETLEFT,
	KEY_BRACKETRIGHT,
	KEY_BACKSLASH,
	KEY_SEMICOLON,
	KEY_APOSTROPHE,
	KEY_COMMA,
	KEY_PERIOD,
	KEY_SLASH,
	KEY_QUOTELEFT,
	KEY_INSERT,
	KEY_DELETE,
	KEY_HOME,
	KEY_END,
	KEY_PAGEUP,
	KEY_PAGEDOWN,
	KEY_LEFT,
	KEY_UP,
	KEY_RIGHT,
	KEY_DOWN,
	KEY_KP_MULTIPLY,
	KEY_KP_DIVIDE,
	KEY_KP_SUBTRACT,
	KEY_KP_PERIOD,
	KEY_KP_ADD,
]

const DISPLAY_NAMES := {
	KEY_ENTER: "Enter",
	KEY_KP_ENTER: "Enter",
	KEY_SPACE: "Space",
	KEY_TAB: "Tab",
	KEY_BACKSPACE: "Backspace",
	KEY_HOME: "Home",
	KEY_END: "End",
	KEY_INSERT: "Ins",
	KEY_DELETE: "Del",
	KEY_PAGEUP: "PgUp",
	KEY_PAGEDOWN: "PgDn",
	KEY_LEFT: "Left",
	KEY_RIGHT: "Right",
	KEY_UP: "Up",
	KEY_DOWN: "Down",
	KEY_BRACKETLEFT: "[",
	KEY_BRACKETRIGHT: "]",
	KEY_EQUAL: "=",
	KEY_MINUS: "-",
	KEY_COMMA: ",",
	KEY_PERIOD: ".",
	KEY_SLASH: "/",
	KEY_BACKSLASH: "\\",
	KEY_SEMICOLON: ";",
	KEY_APOSTROPHE: "'",
	KEY_QUOTELEFT: "`",
	KEY_KP_ADD: "Num+",
	KEY_KP_SUBTRACT: "Num-",
	KEY_KP_MULTIPLY: "Num*",
	KEY_KP_DIVIDE: "Num/",
	KEY_KP_PERIOD: "Num.",
	KEY_KP_0: "Num0",
	KEY_KP_1: "Num1",
	KEY_KP_2: "Num2",
	KEY_KP_3: "Num3",
	KEY_KP_4: "Num4",
	KEY_KP_5: "Num5",
	KEY_KP_6: "Num6",
	KEY_KP_7: "Num7",
	KEY_KP_8: "Num8",
	KEY_KP_9: "Num9",
}


static var _meta_ready := false
static var _specs_cache: Array[Array] = []
static var _default_by_action := {}     # StringName -> int
static var _label_by_action := {}       # StringName -> String
static var _cache_ready := false
static var _key_by_action := {}         # StringName -> int (normalized canonical keycode)
static var _action_by_key := {}         # int -> StringName (reverse map)
static var _key_label_by_action := {}   # StringName -> String (formatted keycap label)
static var _arrow_free := {}            # int (KEY_UP/DOWN/LEFT/RIGHT) -> bool
static var _has_custom := false


static func _ensure_static_meta() -> void:
	if _meta_ready:
		return
	_specs_cache.clear()
	_default_by_action.clear()
	_label_by_action.clear()
	for g in GROUPS:
		for row in g[2]:
			_specs_cache.append(row)
			var act: StringName = row[0]
			_label_by_action[act] = str(row[1])
			_default_by_action[act] = int(row[2])
	_meta_ready = true


static func _rebuild_cache(resolved_by_name: Dictionary) -> void:
	_ensure_static_meta()
	_key_by_action.clear()
	_action_by_key.clear()
	_key_label_by_action.clear()
	_has_custom = false
	for row in _specs_cache:
		var act: StringName = row[0]
		var code := int(resolved_by_name.get(String(act), int(row[2])))
		_key_by_action[act] = code
		_action_by_key[code] = act
		_key_label_by_action[act] = format_key(code)
		if code != int(row[2]):
			_has_custom = true
	for arrow in [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT]:
		_arrow_free[arrow] = not _action_by_key.has(arrow)
	_cache_ready = true


static func is_ready() -> bool:
	return _cache_ready and InputMap.has_action(&"vs_confirm")


static func all_specs() -> Array[Array]:
	_ensure_static_meta()
	return _specs_cache.duplicate()


static func default_map() -> Dictionary:
	_ensure_static_meta()
	var out := {}
	for row in _specs_cache:
		out[String(row[0])] = int(row[2])
	return out


static func has_action(action: StringName) -> bool:
	_ensure_static_meta()
	return _default_by_action.has(action)


static func action_label(action: StringName) -> String:
	_ensure_static_meta()
	return str(_label_by_action.get(action, String(action)))


static func default_key(action: StringName) -> int:
	_ensure_static_meta()
	return int(_default_by_action.get(action, KEY_NONE))


static func weapon_action(index: int) -> StringName:
	if index >= 0 and index < WEAPON_ACTIONS.size():
		return WEAPON_ACTIONS[index]
	return &""


static func normalize_key(code: int) -> int:
	if code == KEY_KP_ENTER:
		return KEY_ENTER
	return code


static func is_bindable_key(raw_code: int) -> bool:
	var code := normalize_key(raw_code)
	if code in RESERVED_KEYS:
		return false
	if code >= KEY_A and code <= KEY_Z:
		return true
	if code >= KEY_0 and code <= KEY_9:
		return true
	if code >= KEY_F1 and code <= KEY_F12:
		return true
	if code >= KEY_KP_0 and code <= KEY_KP_9:
		return true
	return code in EXTRA_ALLOWED_KEYS


static func parse_key(raw: Variant) -> int:
	if raw is bool or raw == null:
		return KEY_NONE
	if raw is int:
		var k := normalize_key(int(raw))
		return k if is_bindable_key(k) else KEY_NONE
	if raw is float:
		var f := float(raw)
		if not is_finite(f) or f != floor(f):
			return KEY_NONE
		var k := normalize_key(int(f))
		return k if is_bindable_key(k) else KEY_NONE
	if raw is String:
		var s := (raw as String).strip_edges()
		if s.is_empty():
			return KEY_NONE
		for k in DISPLAY_NAMES:
			if str(DISPLAY_NAMES[k]).nocasecmp_to(s) == 0:
				var nk := normalize_key(int(k))
				return nk if is_bindable_key(nk) else KEY_NONE
		var found := normalize_key(OS.find_keycode_from_string(s))
		return found if is_bindable_key(found) else KEY_NONE
	return KEY_NONE


static func storage_name(raw_code: int) -> String:
	var code := normalize_key(raw_code)
	if not is_bindable_key(code):
		return ""
	return OS.get_keycode_string(code)


static func format_key(raw_code: int) -> String:
	var code := normalize_key(raw_code)
	if code == KEY_NONE:
		return ""
	if DISPLAY_NAMES.has(code):
		return str(DISPLAY_NAMES[code])
	var s := OS.get_keycode_string(code)
	return s if s != "" else "?"


# Resolve a saved dictionary (action -> key name or int keycode) onto canonical defaults.
# Unknown actions and invalid/reserved keycodes are ignored cleanly.
# If an explicit override takes another action's default key, the two swap cleanly so every action
# stays bound with zero duplicates. Returns {action_str: keycode_int} for all canonical actions.
static func resolve_map(raw: Variant) -> Dictionary:
	var resolved := default_map()
	if not (raw is Dictionary):
		return resolved
	var d := raw as Dictionary
	var locked := {}
	for row in all_specs():
		var name := String(row[0])
		if not d.has(name):
			continue
		var want := parse_key(d[name])
		if want == KEY_NONE:
			continue
		# If another already-locked explicit override claimed this key, keep the earlier one.
		var clash := ""
		for other in resolved:
			if other != name and int(resolved[other]) == want:
				clash = other
				break
		if clash != "" and locked.has(clash):
			continue
		var prev := int(resolved[name])
		resolved[name] = want
		if clash != "":
			resolved[clash] = prev
		locked[name] = true
	# Issue 4320: End ship moved from Space to G. A save made before that and already using G for another order keeps End
	# ship on Space, exactly as that player had it, instead of on whatever key the swap above left over.
	if not locked.has("vs_end_ship") and int(resolved["vs_end_ship"]) != default_key(&"vs_end_ship") and not resolved.values().has(SMART_KEY):
		resolved["vs_end_ship"] = SMART_KEY
	return resolved


# Return a clean JSON-serializable dictionary of only non-default overrides: {action_str: key_string}.
static func sanitize_overrides(raw: Variant) -> Dictionary:
	var resolved := resolve_map(raw)
	var defs := default_map()
	var out := {}
	for row in all_specs():
		var name := String(row[0])
		var code := int(resolved[name])
		if code != int(defs[name]):
			out[name] = storage_name(code)
	return out


static func _make_key_event(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code as Key
	return ev


static func _set_action_events(action: StringName, code: int, all_bound: Dictionary) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	else:
		InputMap.action_erase_events(action)
	InputMap.action_add_event(action, _make_key_event(code))
	# Secondary keypad equivalents: KP_ENTER follows whichever action owns KEY_ENTER;
	# keypad +/- follow default zoom keys when not claimed elsewhere.
	if code == KEY_ENTER:
		InputMap.action_add_event(action, _make_key_event(KEY_KP_ENTER))
	elif action == &"vs_cam_zoom_in" and code == KEY_EQUAL and not all_bound.has(KEY_KP_ADD):
		InputMap.action_add_event(action, _make_key_event(KEY_KP_ADD))
	elif action == &"vs_cam_zoom_out" and code == KEY_MINUS and not all_bound.has(KEY_KP_SUBTRACT):
		InputMap.action_add_event(action, _make_key_event(KEY_KP_SUBTRACT))


static func ensure_defaults() -> void:
	if _cache_ready and InputMap.has_action(&"vs_confirm"):
		return
	_ensure_static_meta()
	var cur := {}
	var missing := false
	for row in _specs_cache:
		var act: StringName = row[0]
		var has_ev := InputMap.has_action(act) and not InputMap.action_get_events(act).is_empty()
		var existing := _read_action_key(act) if has_ev else KEY_NONE
		if not has_ev or not is_bindable_key(existing):
			missing = true
		cur[String(act)] = existing if is_bindable_key(existing) else int(row[2])
	if missing:
		var used := {}
		for k in cur:
			used[int(cur[k])] = true
		for row in _specs_cache:
			var act: StringName = row[0]
			if not InputMap.has_action(act) or InputMap.action_get_events(act).is_empty() or not is_bindable_key(_read_action_key(act)):
				_set_action_events(act, int(cur[String(act)]), used)
	_rebuild_cache(cur)


static func apply(raw: Variant = {}) -> Dictionary:
	_ensure_static_meta()
	var resolved := resolve_map(raw)
	var used := {}
	for k in resolved:
		used[int(resolved[k])] = true
	for row in _specs_cache:
		var act: StringName = row[0]
		_set_action_events(act, int(resolved[String(act)]), used)
	_rebuild_cache(resolved)
	return sanitize_overrides(resolved)


static func _read_action_key(action: StringName) -> int:
	if not InputMap.has_action(action):
		return KEY_NONE
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var ke := ev as InputEventKey
			var code := int(ke.keycode) if ke.keycode != KEY_NONE else int(ke.physical_keycode)
			if is_bindable_key(code):
				return normalize_key(code)
	return KEY_NONE


static func current_key(action: StringName) -> int:
	ensure_defaults()
	if _key_by_action.has(action):
		return int(_key_by_action[action])
	return default_key(action)


static func current_map() -> Dictionary:
	ensure_defaults()
	var out := {}
	for row in _specs_cache:
		var act: StringName = row[0]
		out[String(act)] = int(_key_by_action.get(act, int(row[2])))
	return out


static func current_overrides() -> Dictionary:
	return sanitize_overrides(current_map())


static func has_custom_bindings() -> bool:
	ensure_defaults()
	return _has_custom


static func action_for_key(raw_code: int) -> StringName:
	ensure_defaults()
	var code := normalize_key(raw_code)
	if not is_bindable_key(code):
		return &""
	return _action_by_key.get(code, &"")


static func set_binding(action: StringName, raw_code: int) -> Dictionary:
	ensure_defaults()
	if not has_action(action):
		return {"ok": false, "reason": "unknown_action"}
	var code := normalize_key(raw_code)
	if code == KEY_ESCAPE:
		return {"ok": false, "reason": "reserved_escape"}
	if code == KEY_F9:
		return {"ok": false, "reason": "reserved_playtest_notes"}
	if not is_bindable_key(code):
		return {"ok": false, "reason": "invalid_key"}
	var cur := current_map()
	var name := String(action)
	var prev := int(cur[name])
	if prev == code:
		return {
			"ok": true,
			"changed": false,
			"action": action,
			"key": code,
			"swapped_action": &"",
			"swapped_key": KEY_NONE,
			"overrides": sanitize_overrides(cur),
		}
	var swapped := &""
	for other in cur:
		if other != name and int(cur[other]) == code:
			swapped = StringName(other)
			cur[other] = prev
			break
	cur[name] = code
	var used := {}
	for k in cur:
		used[int(cur[k])] = true
	for row in _specs_cache:
		var act: StringName = row[0]
		_set_action_events(act, int(cur[String(act)]), used)
	_rebuild_cache(cur)
	return {
		"ok": true,
		"changed": true,
		"action": action,
		"key": code,
		"swapped_action": swapped,
		"swapped_key": prev if swapped != &"" else KEY_NONE,
		"overrides": sanitize_overrides(cur),
	}


static func reset_action(action: StringName) -> Dictionary:
	if not has_action(action):
		return {"ok": false, "reason": "unknown_action"}
	return set_binding(action, default_key(action))


static func reset_all() -> Dictionary:
	return apply({})


static func is_action_default(action: StringName) -> bool:
	ensure_defaults()
	return int(_key_by_action.get(action, KEY_NONE)) == int(_default_by_action.get(action, KEY_NONE))


static func key_label(action: StringName) -> String:
	ensure_defaults()
	if _key_label_by_action.has(action):
		return str(_key_label_by_action[action])
	return format_key(default_key(action))


static func keycap_for(action: StringName) -> String:
	return key_label(action)


static func is_pan_arrow_free(arrow_code: int) -> bool:
	ensure_defaults()
	return bool(_arrow_free.get(arrow_code, false))


static func match_pressed(e: InputEventKey, candidates: Array) -> StringName:
	ensure_defaults()
	if e == null or not e.pressed or e.echo:
		return &""
	if e.ctrl_pressed or e.alt_pressed or e.meta_pressed:
		return &""
	for act in candidates:
		var sn := StringName(act)
		if InputMap.has_action(sn) and e.is_action_pressed(sn, false, false):
			return sn
	return &""


static func event_matches(e: InputEventKey, action: StringName) -> bool:
	ensure_defaults()
	if e == null or e.ctrl_pressed or e.alt_pressed or e.meta_pressed:
		return false
	return InputMap.has_action(action) and InputMap.event_is_action(e, action, false)


# Issue 4320: true while Space is free to be the smart key.
static func space_is_smart() -> bool:
	return action_for_key(SMART_KEY) in SMART_OWNERS


static func is_smart_space(e: InputEventKey) -> bool:
	if e == null or not e.pressed or e.echo or e.ctrl_pressed or e.alt_pressed or e.meta_pressed:
		return false
	var code := e.keycode if e.keycode != KEY_NONE else e.physical_keycode
	return code == SMART_KEY and space_is_smart()


static func is_menu_confirm(code: int) -> bool:
	return code in MENU_CONFIRM_KEYS


# A box the player types in has the keyboard, so Space is a letter there and never a confirm.
static func is_typing(from: Node) -> bool:
	var owner: Control = from.get_viewport().gui_get_focus_owner() if from.is_inside_tree() else null
	return owner is LineEdit or owner is TextEdit


# Every key that confirms or ends the ship, for a hover or a help page: "Enter or Space", "Space or G".
static func confirm_keys() -> String:
	return _with_space(&"vs_confirm", "%s or Space")


static func end_ship_keys() -> String:
	return _with_space(&"vs_end_ship", "Space or %s")


static func _with_space(action: StringName, pair: String) -> String:
	var key := key_label(action)
	return pair % key if space_is_smart() and current_key(action) != SMART_KEY else key


static func pan_keys_summary() -> String:
	var u := current_key(&"vs_cam_up")
	var l := current_key(&"vs_cam_left")
	var d := current_key(&"vs_cam_down")
	var r := current_key(&"vs_cam_right")
	if u == KEY_W and l == KEY_A and d == KEY_S and r == KEY_D:
		return "WASD"
	return "%s/%s/%s/%s" % [format_key(u), format_key(l), format_key(d), format_key(r)]


static func weapon_keys_plain() -> String:
	var defs := [KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6]
	var all_def := true
	for i in WEAPON_ACTIONS.size():
		if current_key(WEAPON_ACTIONS[i]) != defs[i]:
			all_def = false
			break
	if all_def:
		return "1 to 6"
	var parts: PackedStringArray = []
	for act in WEAPON_ACTIONS:
		parts.append(key_label(act))
	return "/".join(parts)


static func weapon_keys_bbcode() -> String:
	var defs := [KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6]
	var all_def := true
	for i in WEAPON_ACTIONS.size():
		if current_key(WEAPON_ACTIONS[i]) != defs[i]:
			all_def = false
			break
	if all_def:
		return "[b]1[/b] to [b]6[/b]"
	var parts: PackedStringArray = []
	for act in WEAPON_ACTIONS:
		parts.append("[b]%s[/b]" % key_label(act))
	return "/".join(parts)
