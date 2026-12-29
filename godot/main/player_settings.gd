extends RefCounted
# Read-only settings shared by the game and standalone benches.

const PATH := "user://settings.json"
const NEBULA_WAKE_DEFAULT := true
const BATTLE_DECK_COLLAPSED_DEFAULT := false
const KEY_BINDINGS_KEY := "key_bindings"
const KeyBindings := preload("res://ui/theme/key_bindings.gd")


# Use the same choices as the title and battle menus. JSON numbers parse as floats.
const CHOICES := preload("res://main/title.gd").SETTINGS_CHOICES
const SWITCHES := ["sound", "reduce_flashing", "tips", "fullscreen", "follow", "music", "brisk_camera", "kill_cam",
	"taa", "reduce_motion", "nebula_wake_on", "vsync", "battle_log_enabled", "battle_log_collapsed", "colorblind", "cinema"]
const VOLUMES := ["volume", "music_volume", "effects_volume", "tactical_volume"]


static func _valid(key: String, value: Variant) -> bool:
	if key == KEY_BINDINGS_KEY:
		return value is Dictionary
	if key in SWITCHES:
		return value is bool
	if key in VOLUMES:
		return (value is float or value is int) and is_finite(value) and value >= 0 and value <= 1
	for option in CHOICES[key]:
		var opt: Variant = option[0]
		if (value is float or value is int) and (opt is float or opt is int):
			if is_finite(float(value)) and float(value) == float(opt):
				return true
		elif typeof(value) == typeof(opt) and value == opt:
			return true
	return false


static func read_file(path: String, salvage := false) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(path)) != OK or not j.data is Dictionary:
		return null
	var safe := {}
	for key in j.data:
		if not (key in SWITCHES or key in VOLUMES or CHOICES.has(key) or key == KEY_BINDINGS_KEY):
			continue   # Unknown or retired preferences never enter live settings.
		if _valid(key, j.data[key]):
			if key == KEY_BINDINGS_KEY:
				safe[key] = KeyBindings.sanitize_overrides(j.data[key])
			else:
				safe[key] = j.data[key]
		elif not salvage:
			return null
	return safe


static func read_saved(path: String = PATH) -> Dictionary:
	for candidate in [path, path + ".bak"]:
		var saved: Variant = read_file(candidate)
		if saved is Dictionary:
			return saved
	# Neither copy is intact. Salvage usable fields from primary, or from backup if primary is unreadable.
	for candidate in [path, path + ".bak"]:
		var partial: Variant = read_file(candidate, true)
		if partial is Dictionary:
			return partial
	return {}


static func key_bindings_from(settings: Dictionary) -> Dictionary:
	return KeyBindings.sanitize_overrides(settings.get(KEY_BINDINGS_KEY, {}))


static func ensure_key_bindings() -> void:
	KeyBindings.ensure_defaults()


static func apply_key_bindings(settings_or_overrides: Variant = {}) -> Dictionary:
	var raw: Variant = settings_or_overrides
	if raw is Dictionary and (raw as Dictionary).has(KEY_BINDINGS_KEY):
		raw = (raw as Dictionary)[KEY_BINDINGS_KEY]
	return KeyBindings.apply(raw)


static func load_and_apply_key_bindings(path: String = PATH) -> Dictionary:
	var saved := read_saved(path)
	var overrides: Dictionary = saved.get(KEY_BINDINGS_KEY, {})
	return KeyBindings.apply(overrides)


static func _replace_file(text: String, path: String) -> bool:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.flush()
	var ok := f.get_error() == OK and f.get_length() == text.to_utf8_buffer().size()
	f.close()
	if not ok:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return false
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return false
	return true


static func save_file(path: String, data: Dictionary) -> bool:
	var text := JSON.stringify(data, "  ")
	var previous := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
	if previous == text:
		return true
	if read_file(path) is Dictionary and not _replace_file(previous, path + ".bak"):
		return false
	return _replace_file(text, path)


static func nebula_wake(settings: Dictionary, args: Dictionary = {}) -> bool:
	if args.has("nebula_wake"):
		return str(args["nebula_wake"]) == "true"
	# Issue 1079: only the new key counts. Older builds saved an off-by-default value under "nebula_wake".
	return bool(settings.get("nebula_wake_on", NEBULA_WAKE_DEFAULT))


static func battle_deck_collapsed(settings: Dictionary) -> bool:
	return bool(settings.get("battle_deck_collapsed", BATTLE_DECK_COLLAPSED_DEFAULT))
